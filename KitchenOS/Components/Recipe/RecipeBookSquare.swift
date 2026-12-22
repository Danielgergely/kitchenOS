//
//  RecipeBookSquare.swift
//  KitchenOS
//
//  Created by Daniel Gergely on 2/16/26.
//
import SwiftUI
import SwiftData

struct RecipeBookSquare: View {
    let book: RecipeBook

    var body: some View {
        if !book.isDeleted, book.modelContext != nil {
            let count = book.recipes?.count ?? 0
            DishTile(title: book.title, caption: count == 1 ? "1 recipe" : "\(count) recipes",
                     // A book without a cover borrows the photo of one of its recipes.
                     imageData: book.image ?? book.recipes?.sorted { $0.title < $1.title }.compactMap(\.image).first,
                     symbol: .system(book.icon), style: .book(book.title))
        }
    }
}

extension BlockStyle {
    static func book(_ title: String) -> BlockStyle {
        [.green, .blue, .aubergine, .orange, .pink][stableIndex(title, 5)]
    }
}
