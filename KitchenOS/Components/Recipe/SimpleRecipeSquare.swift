//
//  SimpleRecipeSquare.swift
//  KitchenOS
//
//  Created by Daniel Gergely on 3/21/26.
//
import SwiftUI

/// A recipe inside a store book.
struct SimpleRecipeSquare: View {
    let preview: RecipePreview

    var body: some View {
        DishTile(title: preview.title, caption: "\(preview.timeMinutes) min", symbol: .system("fork.knife"),
                 style: .recipe(title: preview.title, type: .mainDish))
            .overlay(alignment: .bottomTrailing) {
                if let string = preview.imageUrl, let url = URL(string: string) {
                    AsyncImage(url: url) { $0.resizable().scaledToFill() } placeholder: { Color.clear }
                        .frame(width: 120, height: 120)
                        .clipShape(Circle())
                        .offset(x: 18, y: 22)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
    }
}
