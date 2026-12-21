//
//  RecipeStoreView.swift
//  KitchenOS
//
//  Created by Daniel Gergely on 3/21/26.
//
import SwiftUI
import SwiftData
import StoreKit

struct RecipeStoreView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.purchase) private var purchase
    @Query private var existingBooks: [RecipeBook]

    private let store = BookPurchaseStore.shared

    @State private var availableBooks: [StoreRecipeBook] = []
    @State private var isLoading = true
    @State private var listingError: Error?

    @State private var toastMessage: String?
    #if DEBUG
    @State private var debugBook: StoreRecipeBook?
    #endif

    @State private var pendingImport: (backup: TransferBackup, book: StoreRecipeBook)?
    @State private var showingOverwriteAlert = false
    @State private var errorAlert: (title: String, message: String)?

    @Environment(\.horizontalSizeClass) private var sizeClass

    private var gridColumns: [GridItem] {
        sizeClass == .compact
            ? [GridItem(.adaptive(minimum: 150, maximum: 220), spacing: 16)]
            : [GridItem(.adaptive(minimum: 220, maximum: 300), spacing: 20)]
    }

    // The host provides the NavigationStack (More tab on compact, detail column on regular).
    var body: some View {
        ScrollView {
            if isLoading {
                ProgressView().padding(.top, 50)
            } else if let listingError {
                ContentUnavailableView {
                    Label(BookPurchaseStore.isOffline(listingError) ? "You're Offline" : "Store Unavailable",
                          systemImage: BookPurchaseStore.isOffline(listingError) ? "wifi.slash" : "exclamationmark.triangle")
                } description: {
                    Text(BookPurchaseStore.isOffline(listingError) ? "The Recipe Store needs an internet connection." : listingError.localizedDescription)
                } actions: {
                    Button("Try Again") { Task { await fetchBooks() } }
                }
                .padding(.top, 50)
            } else {
                VStack(alignment: .leading) {
                    Text("Featured Cookbooks")
                        .font(.title2.bold())
                        .padding(.horizontal)
                        .padding(.top, 10)

                    if store.productsState == .offline {
                        Label("You're offline. Prices and purchases need a connection.", systemImage: "wifi.slash")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal)
                    }

                    storeGrid
                }
            }
        }
        .navigationTitle("Recipe Store")
        .background(Color(uiColor: .systemGroupedBackground))
        .refreshable { await fetchBooks() }
        .navigationDestination(for: StoreRecipeBook.self) { book in
            StoreBookDetailView(book: book) { perform($0, on: book) }
        }
        .task { await fetchBooks() }
        #if DEBUG
        .navigationDestination(item: $debugBook) { book in
            StoreBookDetailView(book: book) { perform($0, on: book) }
        }
        .onAppear { if SampleData.screen == "storeBook" { debugBook = SampleData.storeBooks.first } }
        #endif
        .overlay(alignment: .top) {
            if let toastMessage {
                Label(toastMessage, systemImage: "checkmark.circle.fill")
                    .font(.headline)
                    .foregroundStyle(.white)
                    .padding()
                    .background(Color.green)
                    .clipShape(Capsule())
                    .shadow(radius: 5)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .padding(.top, 16)
            }
        }
        .alert("Book Already Exists", isPresented: $showingOverwriteAlert, presenting: pendingImport) { pending in
            Button("Overwrite", role: .destructive) {
                finishImport(pending.backup, book: pending.book, overwrite: true)
            }
            Button("Keep Both") {
                finishImport(pending.backup, book: pending.book, overwrite: false)
            }
            Button("Cancel", role: .cancel) { pendingImport = nil }
        } message: { pending in
            Text("'\(pending.book.title)' is already in your library. Overwrite replaces its recipes.")
        }
        .alert(errorAlert?.title ?? "", isPresented: Binding(get: { errorAlert != nil }, set: { if !$0 { errorAlert = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorAlert?.message ?? "")
        }
    }

    // MARK: - Extracted Views

    @ViewBuilder
    private var storeGrid: some View {
        LazyVGrid(columns: gridColumns, spacing: 24) {
            ForEach(availableBooks, id: \.id) { book in
                NavigationLink(value: book) {
                    StoreBookSquare(book: book, action: action(for: book)) {
                        perform(action(for: book), on: book)
                    }
                }
                .buttonStyle(.plain)
            }
        }
        .padding()
    }

    // MARK: - Functions

    private func action(for book: StoreRecipeBook) -> BookAction {
        store.action(for: book, isInLibrary: isInLibrary(book))
    }

    private func isInLibrary(_ book: StoreRecipeBook) -> Bool {
        existingBooks.contains { $0.storefrontId == book.id }
    }

    private func fetchBooks() async {
        do {
            #if DEBUG
            availableBooks = SampleData.isRequested ? SampleData.storeBooks : try await RecipeStoreService.shared.fetchAvailableBooks()
            #else
            availableBooks = try await RecipeStoreService.shared.fetchAvailableBooks()
            #endif
            listingError = nil
            isLoading = false
            if store.importer == nil { store.importer = SwiftDataBookImporter(context: modelContext) }
            await store.catalogDidLoad(availableBooks)
        } catch {
            if availableBooks.isEmpty { listingError = error }
            isLoading = false
        }
    }

    private func perform(_ action: BookAction, on book: StoreRecipeBook) {
        switch action {
        case .buy: buy(book)
        case .get, .download, .downloadAgain: download(book)
        case .loading, .unavailable, .pending, .working: break
        }
    }

    private func buy(_ book: StoreRecipeBook) {
        Task {
            do {
                let result = try await store.buy(book) { product in try await purchase(product) }
                if result == .purchased { showToast("\(book.title) Downloaded") }
            } catch {
                // Paid for, but not delivered: the transaction stays open and Download retries it.
                let message = BookPurchaseStore.isDeviceLimit(error)
                    ? message(for: error)
                    : store.ownedProductIds.contains(book.productId ?? "")
                    ? "The purchase went through but the book didn't download. Tap Download to try again."
                    : message(for: error)
                errorAlert = ("Purchase Failed", message)
            }
        }
    }

    private func download(_ book: StoreRecipeBook) {
        Task {
            do {
                let backup = try await store.fetchBook(book)
                let incomingTitle = backup.books.first?.title ?? book.title
                let titleCollision = existingBooks.contains { $0.title == incomingTitle && $0.storefrontId == nil }
                if isInLibrary(book) || titleCollision {
                    pendingImport = (backup, book)
                    showingOverwriteAlert = true
                } else {
                    finishImport(backup, book: book, overwrite: false)
                }
            } catch {
                errorAlert = ("Download Failed", message(for: error))
            }
        }
    }

    private func finishImport(_ backup: TransferBackup, book: StoreRecipeBook, overwrite: Bool) {
        pendingImport = nil
        Task {
            do {
                try await store.importBook(backup, for: book, overwrite: overwrite)
                showToast("\(book.title) Downloaded")
            } catch {
                errorAlert = ("Download Failed", error.localizedDescription)
            }
        }
    }

    private func message(for error: Error) -> String {
        BookPurchaseStore.isOffline(error) ? "You're offline." : error.localizedDescription
    }

    private func showToast(_ message: String) {
        withAnimation(.spring()) { toastMessage = message }
        Task {
            try? await Task.sleep(for: .seconds(3))
            withAnimation(.easeInOut) { toastMessage = nil }
        }
    }
}
