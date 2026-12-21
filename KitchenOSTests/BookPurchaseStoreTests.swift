//
//  BookPurchaseStoreTests.swift
//  KitchenOSTests
//
//  Paid store books against MealOS.storekit (SKTestSession). The Worker and the library
//  are mocks: .storekit transactions are signed locally, the real Worker rejects them.
//

import Foundation
import StoreKit
import StoreKitTest
import XCTest
@testable import KitchenOS

private final class MockDownloader: StoreBookDownloading {
    var calls: [(bookId: UUID, jws: String?)] = []
    var failure: Error?

    func download(_ book: StoreRecipeBook, signedTransaction: String?) async throws -> TransferBackup {
        calls.append((book.id, signedTransaction))
        if let failure { throw failure }
        return TransferBackup(books: [], recipes: [])
    }
}

private final class MockImporter: StoreBookImporting {
    var imported: [UUID] = []

    func isInLibrary(storeBookId: UUID) -> Bool { imported.contains(storeBookId) }
    func importBook(_ backup: TransferBackup, storeBookId: UUID, overwrite: Bool) throws {
        imported.append(storeBookId)
    }
}

final class BookPurchaseStoreTests: XCTestCase {
    private var session: SKTestSession!
    private var downloader: MockDownloader!
    private var importer: MockImporter!
    private var store: BookPurchaseStore!

    private let pasta = StoreRecipeBook(
        id: UUID(), title: "Pasta Night", description: nil, author: nil, price: 3,
        storekitId: "book.pasta_night", coverImageUrl: nil, jsonDownloadUrl: nil,
        isPublished: true, recipeCount: 5, previewRecipes: nil
    )
    private let free = StoreRecipeBook(
        id: UUID(), title: "Free Soups", description: nil, author: nil, price: 0,
        storekitId: nil, coverImageUrl: nil, jsonDownloadUrl: nil,
        isPublished: true, recipeCount: 3, previewRecipes: nil
    )

    override func setUp() async throws {
        session = try SKTestSession(configurationFileNamed: "MealOS")
        session.disableDialogs = true
        session.resetToDefaultState()
        session.clearTransactions()
        downloader = MockDownloader()
        importer = MockImporter()
        store = BookPurchaseStore(downloader: downloader, importer: importer)
        await store.catalogDidLoad([pasta, free])
    }

    override func tearDown() async throws {
        store.stopListening()
        session.clearTransactions()
    }

    /// The App Store side of a purchase. `Product.purchase` needs a confirmation UI a hosted unit
    /// test can't tap, so the session buys and the store gets the same result `purchase` returns.
    private func buyPasta() async throws -> BookPurchaseResult {
        let bought = try await session.buyProduct(identifier: "book.pasta_night")
        let verificationResult = await latestPasta(id: bought.id); let verification = try XCTUnwrap(verificationResult)
        return try await store.buy(pasta) { _ in .success(verification) }
    }

    /// `Transaction.latest` can lag behind the session by a moment.
    private func latestPasta(id: UInt64? = nil) async -> VerificationResult<Transaction>? {
        let end = Date().addingTimeInterval(5)
        repeat {
            if let result = await Transaction.latest(for: "book.pasta_night"),
               id == nil || (try? result.payloadValue.id) == id {
                return result
            }
            try? await Task.sleep(for: .milliseconds(100))
        } while Date() < end
        return nil
    }

    private func unfinishedProductIds() async -> [String] {
        var ids: [String] = []
        for await result in Transaction.unfinished {
            if case .verified(let tx) = result { ids.append(tx.productID) }
        }
        return ids
    }

    /// StoreKit applies refunds and approvals a moment later.
    private func eventually(_ condition: () async -> Bool, timeout: TimeInterval = 10) async -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if await condition() { return true }
            try? await Task.sleep(for: .milliseconds(200))
        }
        return await condition()
    }

    func testPriceComesFromStoreKit() {
        XCTAssertEqual(store.productsState, .loaded)
        guard case .buy(let price) = store.action(for: pasta, isInLibrary: false) else {
            return XCTFail("expected a buy action, got \(store.action(for: pasta, isInLibrary: false))")
        }
        XCTAssertFalse(price.isEmpty)
        XCTAssertEqual(store.action(for: free, isInLibrary: false), .get)
    }

    func testPurchaseDownloadsWithJWSImportsAndFinishes() async throws {
        let result = try await buyPasta()

        XCTAssertEqual(result, .purchased)
        XCTAssertEqual(downloader.calls.map(\.bookId), [pasta.id])
        XCTAssertEqual(downloader.calls.first?.jws?.split(separator: ".").count, 3, "sends the transaction JWS")
        XCTAssertEqual(importer.imported, [pasta.id])
        XCTAssertTrue(store.ownedProductIds.contains("book.pasta_night"))
        let unfinished = await unfinishedProductIds()
        XCTAssertTrue(unfinished.isEmpty)
        XCTAssertEqual(store.action(for: pasta, isInLibrary: true), .downloadAgain)
    }

    func testFailedDownloadLeavesPurchaseUnfinishedUntilRetry() async throws {
        downloader.failure = MealOSAPIError.network(.notConnectedToInternet)
        do {
            _ = try await buyPasta()
            XCTFail("expected the download to fail")
        } catch {}

        XCTAssertTrue(importer.imported.isEmpty)
        let pendingBefore = await unfinishedProductIds()
        XCTAssertEqual(pendingBefore, ["book.pasta_night"])
        XCTAssertEqual(store.action(for: pasta, isInLibrary: false), .download)

        downloader.failure = nil
        await store.deliverUnfinished()

        XCTAssertEqual(importer.imported, [pasta.id])
        let pendingAfter = await unfinishedProductIds()
        XCTAssertTrue(pendingAfter.isEmpty)
    }

    func testRefundRemovesOwnershipButKeepsTheBook() async throws {
        _ = try await buyPasta()
        await store.refreshEntitlements()
        XCTAssertTrue(store.ownedProductIds.contains("book.pasta_night"))

        let transaction = try XCTUnwrap(session.allTransactions().first { $0.productIdentifier == "book.pasta_night" })
        try session.refundTransaction(identifier: transaction.identifier)

        let revoked = await eventually {
            if case .verified(let tx)? = await latestPasta() { return tx.revocationDate != nil }
            return false
        }
        XCTAssertTrue(revoked)

        // The refund as Transaction.updates delivers it.
        let refundedResult = await latestPasta(); let refunded = try XCTUnwrap(refundedResult)
        await store.handle(refunded)
        XCTAssertFalse(store.ownedProductIds.contains("book.pasta_night"))
        await store.refreshEntitlements()
        XCTAssertFalse(store.ownedProductIds.contains("book.pasta_night"))
        XCTAssertEqual(importer.imported, [pasta.id], "a refund never deletes library data")
        XCTAssertNotEqual(store.action(for: pasta, isInLibrary: false), .download)
    }

    func testAskToBuyIsPendingThenDeliveredWhenApproved() async throws {
        let result = try await store.buy(pasta) { _ in .pending }

        XCTAssertEqual(result, .pending)
        XCTAssertEqual(store.action(for: pasta, isInLibrary: false), .pending)
        XCTAssertTrue(downloader.calls.isEmpty)

        // The parent approves. SKTestSession can't approve a StoreKit 2 Ask to Buy (SKInternalErrorDomain 17)
        // and doesn't emit its own purchases on Transaction.updates, so the test hands the approved
        // transaction to `handle`, which is what the updates listener calls.
        let bought = try await session.buyProduct(identifier: "book.pasta_night")
        let approvedResult = await latestPasta(id: bought.id); let approved = try XCTUnwrap(approvedResult)
        await store.handle(approved)

        XCTAssertEqual(importer.imported, [pasta.id])
        XCTAssertTrue(store.ownedProductIds.contains("book.pasta_night"))
        XCTAssertFalse(store.pendingProductIds.contains("book.pasta_night"))
        let unfinished = await unfinishedProductIds()
        XCTAssertTrue(unfinished.isEmpty)
    }

    func testCancelledPurchaseChangesNothing() async throws {
        let result = try await store.buy(pasta) { _ in .userCancelled }
        XCTAssertEqual(result, .cancelled)
        XCTAssertTrue(downloader.calls.isEmpty)
        XCTAssertFalse(store.ownedProductIds.contains("book.pasta_night"))
    }

    func testFreeBookDownloadsWithoutTransaction() async throws {
        _ = try await store.fetchBook(free)
        XCTAssertEqual(downloader.calls.count, 1)
        XCTAssertNil(downloader.calls.first?.jws)
    }

    func testPaidBookWithoutProductIsNotAvailable() async {
        let unknown = StoreRecipeBook(
            id: UUID(), title: "Old", description: nil, author: nil, price: 2,
            storekitId: "com.kitchenos.Missing", coverImageUrl: nil, jsonDownloadUrl: nil,
            isPublished: true, recipeCount: nil, previewRecipes: nil
        )
        let noId = StoreRecipeBook(
            id: UUID(), title: "No id", description: nil, author: nil, price: 2,
            storekitId: "  ", coverImageUrl: nil, jsonDownloadUrl: nil,
            isPublished: true, recipeCount: nil, previewRecipes: nil
        )
        await store.catalogDidLoad([pasta, unknown, noId])
        XCTAssertEqual(store.action(for: unknown, isInLibrary: false), .unavailable)
        XCTAssertEqual(store.action(for: noId, isInLibrary: false), .unavailable)
    }
}

final class BookActionTests: XCTestCase {
    private func resolve(
        paid: Bool = true, price: String? = "CHF 3.00", loading: Bool = false,
        owned: Bool = false, inLibrary: Bool = false, pending: Bool = false, busy: Bool = false
    ) -> BookAction {
        BookAction.resolve(isPaid: paid, displayPrice: price, productsLoading: loading,
                           isOwned: owned, isInLibrary: inLibrary, isPending: pending, isBusy: busy)
    }

    func testStates() {
        XCTAssertEqual(resolve(), .buy(price: "CHF 3.00"))
        XCTAssertEqual(resolve(price: nil, loading: true), .loading)
        XCTAssertEqual(resolve(price: nil), .unavailable)
        XCTAssertEqual(resolve(paid: false, price: nil), .get)
        XCTAssertEqual(resolve(owned: true), .download)
        XCTAssertEqual(resolve(owned: true, inLibrary: true), .downloadAgain)
        XCTAssertEqual(resolve(pending: true), .pending)
        XCTAssertEqual(resolve(inLibrary: true, busy: true), .working)
    }
}
