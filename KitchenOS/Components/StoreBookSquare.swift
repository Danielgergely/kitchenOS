//
//  StoreBookSquare.swift
//  KitchenOS
//
//  Created by Daniel Gergely on 3/21/26.
//
import SwiftUI

struct StoreBookSquare: View {
    let book: StoreRecipeBook
    let action: BookAction
    let onAction: () -> Void
    
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            
            // --- Cover Image ---
            ZStack {
                if let urlString = book.coverImageUrl, let url = URL(string: urlString) {
                    AsyncImage(url: url) { phase in
                        if let image = phase.image {
                            Color.clear
                                .overlay(
                                    image
                                        .resizable()
                                        .scaledToFill()
                                )
                                .clipped()
                        } else {
                            ZStack {
                                Color(uiColor: .secondarySystemBackground)
                                ProgressView()
                            }
                        }
                    }
                } else {
                    ZStack {
                        Color(uiColor: .secondarySystemBackground)
                        Image(systemName: "book.closed").foregroundStyle(.tertiary).font(.largeTitle)
                    }
                }
            }
            .frame(height: 180)
            .frame(maxWidth: .infinity)
            
            // --- Details & Button Area ---
            VStack(alignment: .leading, spacing: 6) {
                // Title
                Text(book.title)
                    .font(.headline)
                    .lineLimit(1)
                
                // Recipe Count
                if let count = book.recipeCount {
                    Text("\(count) Recipes")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                
                HStack(alignment: .center) {
                    Spacer()
                    BookActionButton(action: action, onTap: onAction)
                }
                .padding(.top, 4)
            }
            .padding(12)
        }
        // --- CARD STYLING ---
        .background(Color(uiColor: .secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .stroke(Color.primary.opacity(0.1), lineWidth: 1) // Subtle border
        )
        .shadow(color: .black.opacity(0.2), radius: 8, x: 0, y: 4) // Drop shadow
        .contentShape(Rectangle()) // Ensures the whole card is tappable
    }
}

