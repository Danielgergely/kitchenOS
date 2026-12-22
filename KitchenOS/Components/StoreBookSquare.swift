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
        let style = BlockStyle.book(book.title)
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(book.title).font(.block(.headline, .heavy)).lineLimit(2, reservesSpace: true).multilineTextAlignment(.leading)
                if let count = book.recipeCount { Text("\(count) recipes").font(.block(.footnote, .bold)) }
            }
            .padding([.horizontal, .top], 16)
            BookPlate(url: book.coverImageUrl, size: 130)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .offset(x: 26)
            BookActionButton(action: action, onTap: onAction).padding([.horizontal, .bottom], 12)
        }
        .foregroundStyle(style.ink)
        .background(style.fill)
        .clipShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
        .contentShape(Rectangle())
    }
}

/// A store book's cover on a plate, a book symbol without one.
struct BookPlate: View {
    let url: String?
    let size: CGFloat

    var body: some View {
        ZStack {
            Plate(symbol: .system("book.fill"), size: size)
            if let url, let link = URL(string: url) {
                AsyncImage(url: link) { $0.resizable().scaledToFill() } placeholder: { Color.clear }
                    .frame(width: size, height: size)
                    .clipShape(Circle())
            }
        }
        .accessibilityHidden(true)
    }
}
