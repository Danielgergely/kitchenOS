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
            Color.clear
                .aspectRatio(1, contentMode: .fit)
                .overlay {
                    if let urlString = book.coverImageUrl, let url = URL(string: urlString) {
                        AsyncImage(url: url) { phase in
                            if let image = phase.image {
                                image.resizable().scaledToFill()
                            } else if phase.error != nil {
                                placeholder
                            } else {
                                ZStack {
                                    Color(uiColor: .secondarySystemBackground)
                                    ProgressView()
                                }
                            }
                        }
                    } else {
                        placeholder
                    }
                }
                .clipped()
                .accessibilityHidden(true)

            // --- Details & Button Area ---
            VStack(alignment: .leading, spacing: 4) {
                Text(book.title)
                    .font(.headline)
                    .lineLimit(2, reservesSpace: true)

                if let count = book.recipeCount {
                    Text("\(count) Recipes")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                BookActionButton(action: action, onTap: onAction)
                    .padding(.top, 6)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        // --- CARD STYLING ---
        .background(Color(uiColor: .secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.08), radius: 8, x: 0, y: 4)
        .contentShape(Rectangle())
    }

    private var placeholder: some View {
        ZStack {
            Color(uiColor: .secondarySystemBackground)
            Image(systemName: "book.closed").foregroundStyle(.tertiary).font(.largeTitle)
        }
    }
}

