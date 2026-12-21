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

    let gridColumns = [GridItem(.adaptive(minimum: 140, maximum: 180), spacing: 16)]
    
    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                
                // --- HERO BACKGROUND & COVER ---
                ZStack(alignment: .bottom) {
                    if let urlString = book.coverImageUrl, let url = URL(string: urlString) {
                        AsyncImage(url: url) { phase in
                            if let image = phase.image {
                                image.resizable()
                                     .scaledToFill()
                                     .frame(height: 320)
                                     .blur(radius: 30)
                                     .clipped()
                                     .overlay(
                                        LinearGradient(
                                            colors: [.clear, Color(uiColor: .systemBackground)],
                                            startPoint: .center,
                                            endPoint: .bottom
                                        )
                                     )
                            } else {
                                Color.secondary.opacity(0.1).frame(height: 320)
                            }
                        }
                    }
                    
                    // The Actual Crisp Cover Image
                    if let urlString = book.coverImageUrl, let url = URL(string: urlString) {
                        AsyncImage(url: url) { phase in
                            if let image = phase.image {
                                image.resizable()
                                     .scaledToFill()
                                     .frame(width: 180, height: 180)
                                     .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                                     .accessibilityHidden(true)
                                     .shadow(color: .black.opacity(0.3), radius: 20, y: 10)
                            }
                        }
                        .offset(y: 40)
                    }
                }
                .padding(.bottom, 60)
                
                
                VStack(spacing: 28) {
                    // --- TITLE & INFO ---
                    VStack(spacing: 8) {
                        Text(book.title)
                            .font(.title.bold())
                            .multilineTextAlignment(.center)
                        
                        if let count = book.recipeCount {
                            Label("\(count) Recipes", systemImage: "book.pages")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }

                        BookActionButton(action: action, prominent: true) { onAction(action) }
                            .padding(.top, 8)

                        if let note = statusNote {
                            Label(note.text, systemImage: note.icon)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                        }
                    }
                    .padding(.horizontal)
                    
                    // --- DESCRIPTION ---
                    if let desc = book.description, !desc.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("About this Cookbook")
                                .font(.title3.bold())
                            Text(desc)
                                .foregroundStyle(.secondary)
                                .lineSpacing(4)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding()
                        .background(Color(uiColor: .secondarySystemBackground))
                        .clipShape(RoundedRectangle(cornerRadius: 16))
                        .padding(.horizontal)
                    }
                    
                    // --- RECIPES PREVIEW GRID ---
                    if let previews = book.previewRecipes, !previews.isEmpty {
                        VStack(alignment: .leading, spacing: 16) {
                            Text("Included Recipes")
                                .font(.title3.bold())
                                .padding(.horizontal)
                            
                            LazyVGrid(columns: gridColumns, spacing: 16) {
                                ForEach(previews, id: \.title) { preview in
                                    SimpleRecipeSquare(preview: preview)
                                        .frame(height: 160)
                                }
                            }
                            .padding(.horizontal)
                        }
                    }
                }
            }
            .padding(.bottom, 40)
        }
        .navigationBarTitleDisplayMode(.inline)
        .ignoresSafeArea(edges: .top)
    }
}
