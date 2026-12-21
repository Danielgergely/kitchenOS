//
//  ShoppingListWidget.swift
//  KitchenOS
//
//  Created by Daniel Gergely on 3/8/26.
//
import SwiftUI

struct ShoppingListWidget: View {
    let items: [ShoppingItem]
    let size: WidgetSize
    
    var body: some View {
        BaseWidgetLayout(
            size: size,
            color: .orange,
            icon: "cart",
            title: "Shopping",
            subtitle: items.isEmpty ? "All caught up!" : "\(items.count) items"
        ) {
            if !items.isEmpty {
                Text("\(items.count)")
                    .font(.system(size == .large ? .largeTitle : .title, design: .rounded, weight: .bold))
                    .accessibilityLabel(items.count == 1 ? "1 item to buy" : "\(items.count) items to buy")
                VStack(alignment: .leading, spacing: 4) {
                    // Show more items if it's a large widget, fewer if small
                    let displayCount = size == .small ? 2 : 4
                    ForEach(items.prefix(displayCount)) { item in
                        Label(item.name, systemImage: "circle")
                            .lineLimit(1)
                    }
                }
                .font(size == .large ? .subheadline : .caption)
                .foregroundStyle(.secondary)
            }
        }
    }
}
