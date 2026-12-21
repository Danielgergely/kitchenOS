//
//  BookPurchaseStore.swift
//  KitchenOS
//
//  Paid Recipe Store books are non-consumable IAPs; the product id is the listing's
//  `storekit_id`. A purchase is finished only after the book is in the library, so a
//  failed download stays in Transaction.unfinished and is delivered again later.
//

import Foundation
import Observation
import StoreKit
import SwiftData

enum BookStoreError: LocalizedError, Equatable {
    case productUnavailable
    case unverified
    case downloadFailed
    case notReady
    case deviceLimit

    var errorDescription: String? {
        switch self {
        case .deviceLimit: "This purchase is already used on 10 devices."
        case .productUnavailable: "This book isn't available for purchase."
        case .unverified: "The App Store couldn't verify this purchase."
        case .downloadFailed: "The book couldn't be downloaded."
        case .notReady: "The library isn't open yet."
        }
    }
}

/// What the buy/download button of a store book does.
enum BookAction: Equatable {
    case loading
    case unavailable
    case buy(price: String)
    case get
    case download
    case downloadAgain
    case pending
    case working

    static func resolve(
        isPaid: Bool,
        displayPrice: String?,
        productsLoading: Bool,
        isOwned: Bool,
        isInLibrary: Bool,
        isPending: Bool,
        isBusy: Bool
    ) -> BookAction {
        if isBusy { return .working }
        // A paid book that isn't owned (never bought, or refunded) sells even when it's in the library.
        if isPaid && !isOwned {
            if isPending { return .pending }
            if let displayPrice { return .buy(price: displayPrice) }
            return productsLoading ? .loading : .unavailable
        }
        if isInLibrary { return .downloadAgain }
        return isPaid ? .download : .get
    }
}

enum BookPurchaseResult: Equatable {
    case purchased
    case pending
    case cancelled
}

extension StoreRecipeBook {
    var isPaid: Bool { price > 0 }

    /// The App Store product id; nil for free books and paid books without one.
    var productId: String? {
        guard isPaid, let id = storekitId?.trimmingCharacters(in: .whitespacesAndNewlines), !id.isEmpty else { return nil }
        return id
    }
}

@Observable
final class BookPurchaseStore {
    static let shared = BookPurchaseStore(downloader: WorkerBookDownloader())

    enum ProductsState: Equatable {
        case idle, loading, loaded, offline, failed
    }

    private(set) var products: [String: Product] = [:]
    private(set) var productsState: ProductsState = .idle
    private(set) var ownedProductIds: Set<String> = []
    private(set) var pendingProductIds: Set<String> = []
    private(set) var busyBookIds: Set<UUID> = []

    @ObservationIgnored var importer: StoreBookImporting?
    @ObservationIgnored private let downloader: StoreBookDownloading
    @ObservationIgnored private var booksByProductId: [String: StoreRecipeBook] = [:]
    @ObservationIgnored private var deliveringTransactions: Set<UInt64> = []
    @ObservationIgnored private var updatesTask: Task<Void, Never>?
    @ObservationIgnored private let defaults: UserDefaults
    private static let deviceLimitedKey = "deviceLimitedBookProducts"

    init(downloader: StoreBookDownloading, importer: StoreBookImporting? = nil, defaults: UserDefaults = .standard) {
        self.downloader = downloader
        self.importer = importer
        self.defaults = defaults
    }

    /// Purchases the Worker refused with `purchase_device_limit`. Launch and listing retries skip them;
    /// only an explicit Download tries again.
    private(set) var deviceLimitedProductIds: Set<String> {
        get { Set(defaults.stringArray(forKey: Self.deviceLimitedKey) ?? []) }
        set { defaults.set(Array(newValue).sorted(), forKey: Self.deviceLimitedKey) }
    }

    static func isDeviceLimit(_ error: Error) -> Bool {
        if let error = error as? BookStoreError { return error == .deviceLimit }
        if case .server(403, "purchase_device_limit", _)? = error as? MealOSAPIError { return true }
        return false
    }

    // MARK: Lifecycle

    /// Called once at app start. Skipped under XCTest: tests drive their own instances.
    func start(container: ModelContainer) {
        guard NSClassFromString("XCTestCase") == nil, updatesTask == nil else { return }
        importer = SwiftDataBookImporter(context: container.mainContext)
        listenForTransactions()
        Task {
            await refreshEntitlements()
            await deliverUnfinishedIfNeeded()
        }
    }

    func listenForTransactions() {
        guard updatesTask == nil else { return }
        updatesTask = Task { [weak self] in
            for await result in Transaction.updates {
                await self?.handle(result)
            }
        }
    }

    func stopListening() {
        updatesTask?.cancel()
        updatesTask = nil
    }

    /// Unfinished purchases need the listing (product id → book id). Fetch it only when there are some.
    private func deliverUnfinishedIfNeeded() async {
        var hasUnfinished = false
        for await result in Transaction.unfinished {
            if case .verified(let tx) = result, tx.productType == .nonConsumable { hasUnfinished = true; break }
        }
        guard hasUnfinished else { return }
        if booksByProductId.isEmpty, let books = try? await RecipeStoreService.shared.fetchAvailableBooks() {
            setCatalog(books)
        }
        await deliverUnfinished()
    }

    // MARK: Catalog & products

    /// Call after the listing is fetched: loads prices and retries any undelivered purchase.
    func catalogDidLoad(_ books: [StoreRecipeBook]) async {
        setCatalog(books)
        await loadProducts()
        await refreshEntitlements()
        await deliverUnfinished()
    }

    private func setCatalog(_ books: [StoreRecipeBook]) {
        booksByProductId = Dictionary(
            books.compactMap { book in book.productId.map { ($0, book) } },
            uniquingKeysWith: { first, _ in first }
        )
    }

    func loadProducts() async {
        let ids = Set(booksByProductId.keys)
        guard !ids.isEmpty else { productsState = .loaded; return }
        productsState = .loading
        do {
            let loaded = try await Product.products(for: ids)
            products = Dictionary(loaded.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            productsState = .loaded
        } catch {
            productsState = Self.isOffline(error) ? .offline : .failed
        }
    }

    func action(for book: StoreRecipeBook, isInLibrary: Bool) -> BookAction {
        let productId = book.productId
        return BookAction.resolve(
            isPaid: book.isPaid,
            displayPrice: productId.flatMap { products[$0]?.displayPrice },
            productsLoading: productsState == .loading || productsState == .idle,
            isOwned: productId.map(ownedProductIds.contains) ?? false,
            isInLibrary: isInLibrary,
            isPending: productId.map(pendingProductIds.contains) ?? false,
            isBusy: busyBookIds.contains(book.id)
        )
    }

    // MARK: Purchase

    /// Buys and delivers a paid book. `purchase` is SwiftUI's `PurchaseAction` in the app, `Product.purchase()` in tests.
    func buy(
        _ book: StoreRecipeBook,
        using purchase: (Product) async throws -> Product.PurchaseResult
    ) async throws -> BookPurchaseResult {
        guard let productId = book.productId, let product = products[productId] else {
            throw BookStoreError.productUnavailable
        }
        busyBookIds.insert(book.id)
        defer { busyBookIds.remove(book.id) }

        switch try await purchase(product) {
        case .success(let verification):
            guard case .verified(let transaction) = verification, transaction.productID == productId else {
                throw BookStoreError.unverified
            }
            pendingProductIds.remove(productId)
            ownedProductIds.insert(productId)
            try await deliver(transaction, jws: verification.jwsRepresentation, book: book)
            return .purchased
        case .pending:
            pendingProductIds.insert(productId)
            return .pending
        case .userCancelled:
            return .cancelled
        @unknown default:
            return .cancelled
        }
    }

    /// Downloads a free or already-owned book. The caller imports it (it may ask before overwriting).
    func fetchBook(_ book: StoreRecipeBook) async throws -> TransferBackup {
        busyBookIds.insert(book.id)
        defer { busyBookIds.remove(book.id) }
        var jws: String?
        if let productId = book.productId {
            guard let latest = await Transaction.latest(for: productId),
                  case .verified(let transaction) = latest,
                  transaction.revocationDate == nil else {
                throw BookStoreError.productUnavailable
            }
            jws = latest.jwsRepresentation
        }
        do {
            let backup = try await downloader.download(book, signedTransaction: jws)
            if let productId = book.productId { deviceLimitedProductIds.remove(productId) }
            return backup
        } catch where Self.isDeviceLimit(error) {
            if let productId = book.productId { deviceLimitedProductIds.insert(productId) }
            throw BookStoreError.deviceLimit
        }
    }

    /// Imports a book fetched with `fetchBook`, then finishes a purchase that was waiting for it.
    func importBook(_ backup: TransferBackup, for book: StoreRecipeBook, overwrite: Bool) async throws {
        guard let importer else { throw BookStoreError.notReady }
        try importer.importBook(backup, storeBookId: book.id, overwrite: overwrite)
        if book.productId != nil { await deliverUnfinished() }
    }

    func restore() async throws {
        try await AppStore.sync()
        await refreshEntitlements()
        await deliverUnfinished()
    }

    // MARK: Transactions

    func refreshEntitlements() async {
        var owned: Set<String> = []
        for await result in Transaction.currentEntitlements {
            if case .verified(let tx) = result, tx.productType == .nonConsumable, tx.revocationDate == nil {
                owned.insert(tx.productID)
            }
        }
        ownedProductIds = owned
    }

    func deliverUnfinished() async {
        for await result in Transaction.unfinished {
            await handle(result)
        }
    }

    /// Updates, Ask to Buy approvals, other devices, refunds. Failures stay silent: the next launch retries.
    func handle(_ result: VerificationResult<Transaction>) async {
        // Books are the only non-consumables; anything else (a future subscription) isn't ours to finish.
        guard case .verified(let tx) = result, tx.productType == .nonConsumable else { return }
        pendingProductIds.remove(tx.productID)
        if tx.revocationDate != nil {
            // Refunded: no longer owned. The book stays in the library.
            ownedProductIds.remove(tx.productID)
            await tx.finish()
            return
        }
        ownedProductIds.insert(tx.productID)
        guard let book = booksByProductId[tx.productID] else { return }
        if importer?.isInLibrary(storeBookId: book.id) == true {
            // Reached the library another way: nothing to download, so don't leave it unfinished.
            deviceLimitedProductIds.remove(tx.productID)
            await tx.finish()
            return
        }
        guard !deviceLimitedProductIds.contains(tx.productID) else { return }
        try? await deliver(tx, jws: result.jwsRepresentation, book: book)
    }

    private func deliver(_ transaction: Transaction, jws: String, book: StoreRecipeBook) async throws {
        guard !deliveringTransactions.contains(transaction.id) else { return }
        deliveringTransactions.insert(transaction.id)
        defer { deliveringTransactions.remove(transaction.id) }

        guard let importer else { throw BookStoreError.notReady }
        if !importer.isInLibrary(storeBookId: book.id) {
            let backup: TransferBackup
            do {
                backup = try await downloader.download(book, signedTransaction: jws)
            } catch where Self.isDeviceLimit(error) {
                // Left unfinished so a later Download (after another device drops off) still works.
                deviceLimitedProductIds.insert(transaction.productID)
                throw BookStoreError.deviceLimit
            }
            try importer.importBook(backup, storeBookId: book.id, overwrite: false)
        }
        deviceLimitedProductIds.remove(transaction.productID)
        await transaction.finish()
    }

    static func isOffline(_ error: Error) -> Bool {
        if let error = error as? StoreKitError, case .networkError = error { return true }
        if let error = error as? URLError {
            return [.notConnectedToInternet, .networkConnectionLost, .cannotFindHost, .cannotConnectToHost, .timedOut]
                .contains(error.code)
        }
        if let error = error as? MealOSAPIError {
            switch error {
            case .network, .timeout: return true
            default: return false
            }
        }
        return false
    }
}
