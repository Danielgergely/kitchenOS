//
//  StoreBookDetailView.swift
//  KitchenOS
//
//  Created by Daniel Gergely on 3/21/26.
//
import SwiftUI
import SwiftData

struct StoreBookDetailView: View {
    let book: StoreRecipeBook
    let onAction: (BookAction) -> Void

    @Query private var existingBooks: [RecipeBook]
    private let store = BookPurchaseStore.shared

    private var action: BookAction {
        store.action(for: book, isInLibrary: existingBooks.contains { $0.storefrontId == book.id })
    }
    
    private var statusNote: (text: String, icon: String)? {
        switch action {
        case .unavailable: ("This book isn't available right now.", "exclamationmark.circle")
        case .pending: ("Waiting for approval. The book downloads once it's approved.", "clock")
        case .downloadAgain: ("In your library. Download again to restore the original recipes.", "checkmark.circle")
        case .buy where store.productsState == .offline: ("You're offline. Purchases need a connection.", "wifi.slash")
        case .loading where store.productsState == .offline: ("You're offline. Prices need a connection.", "wifi.slash")
        default: nil
        }
    }

    var body: some View {
        let style = BlockStyle.book(book.title)
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 10) {
                    Text([book.recipeCount.map { "\($0) recipes" }, book.author].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.block(.subheadline, .bold))
                    Text(book.title).font(.block(.largeTitle, .black)).accessibilityAddTraits(.isHeader)
                        .padding(.trailing, 40)
                    BookPlate(url: book.coverImageUrl, size: 230)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .offset(x: 54)
                    BookActionButton(action: action, prominent: true) { onAction(action) }
                    if let note = statusNote {
                        Label(note.text, systemImage: note.icon).font(.block(.footnote, .bold))
                    }
                }
                .foregroundStyle(style.ink)
                .padding(20)
                .background(style.fill)
                .clipShape(RoundedRectangle(cornerRadius: 36, style: .continuous))

                if let desc = book.description, !desc.isEmpty {
                    Text(desc).foregroundStyle(Theme.ink).lineSpacing(3)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .cardBlock()
                }

                if let previews = book.previewRecipes, !previews.isEmpty {
                    SectionTitle(text: "Inside")
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 150, maximum: 240), spacing: 12)], spacing: 12) {
                        ForEach(previews, id: \.title) { SimpleRecipeSquare(preview: $0) }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 32)
            .frame(maxWidth: 680)
            .frame(maxWidth: .infinity)
        }
        .navigationBarTitleDisplayMode(.inline)
        .themedGround()
    }
}
