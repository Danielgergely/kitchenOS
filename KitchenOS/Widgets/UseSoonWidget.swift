//
//  UseSoonWidget.swift
//  KitchenOS
//
//  Pantry items that expire within three days, soonest first.
//

import SwiftUI

struct UseSoonWidget: View {
    let items: [PantryItem]
    let isPantryEmpty: Bool
    let size: WidgetSize

    var body: some View {
        BaseWidgetLayout(
            size: size,
            color: .red,
            icon: "clock.badge.exclamationmark",
            title: "Use Soon",
            subtitle: subtitle
        ) {
            ZStack {
                Circle().fill(Color.red.opacity(0.1))
                Image(systemName: "clock.badge.exclamationmark")
                    .font(.title)
                    .foregroundStyle(.red)
                    .accessibilityHidden(true)
            }
        } extraStats: {
            if items.isEmpty {
                Text(isPantryEmpty ? "No stock yet" : "All fresh")
                    .font(.headline)
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(items.prefix(size == .large ? 3 : 2)) { item in
                        HStack(spacing: 6) {
                            Text(item.name.capitalized)
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            if let useBy = item.useBy {
                                Text(useBy, format: .dateTime.weekday(.abbreviated).day())
                                    .foregroundStyle(useBy < Calendar.current.startOfDay(for: Date()) ? .red : .secondary)
                            }
                        }
                    }
                }
                .font(.subheadline)
            }
        }
    }

    private var subtitle: String {
        if items.isEmpty { return isPantryEmpty ? "Scan a receipt to fill the pantry" : "Nothing expires in 3 days" }
        return items.count == 1 ? "1 item expiring" : "\(items.count) items expiring"
    }
}
