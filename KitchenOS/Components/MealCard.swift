//
//  MealCard.swift
//  KitchenOS
//
//  Full-width meal rows for the one-day-per-page Week Plan on compact width.
//

import SwiftUI

/// One planned meal: thumbnail or symbol tile, title, meta line, and a menu with the card's actions.
struct MealCard<Actions: View>: View {
    let slot: MealType
    let title: String
    var meta: [String] = []
    var imageData: Data?
    var symbol: String = "frying.pan.fill"
    var tint: Color = .blue
    var rating: Int?
    var isCooked = false
    var imageOpacity: Double = 1
    var votes: VoteChips?
    var sharedVotes: SharedVoteChips?
    let onTap: () -> Void
    @ViewBuilder var actions: () -> Actions

    var body: some View {
        HStack(spacing: 0) {
            Button(action: onTap) {
                HStack(spacing: 12) {
                    tile
                    VStack(alignment: .leading, spacing: 4) {
                        Text(title)
                            .font(.headline)
                            .foregroundStyle(.primary)
                            .multilineTextAlignment(.leading)
                            .lineLimit(2)
                        if !meta.isEmpty {
                            Text(meta.joined(separator: " · "))
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        if isCooked || rating != nil || votes != nil || sharedVotes != nil {
                            HStack(spacing: 6) {
                                if isCooked {
                                    Label("Cooked", systemImage: "checkmark.circle.fill")
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(.green)
                                }
                                if let rating {
                                    HStack(spacing: 1) {
                                        ForEach(0..<rating, id: \.self) { _ in
                                            Image(systemName: "star.fill").font(.caption2).foregroundStyle(.yellow)
                                        }
                                    }
                                    .accessibilityLabel("\(rating) stars")
                                }
                                if let votes { votes }
                                if let sharedVotes { sharedVotes }
                            }
                        }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Menu {
                actions()
            } label: {
                Image(systemName: "ellipsis")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .tint(.secondary)
            .accessibilityLabel("Actions for \(title)")
        }
        .padding(.leading, 8)
        .padding(.vertical, 8)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .contain)
    }

    private var tile: some View {
        ZStack {
            if let imageData, let image = UIImage(data: imageData) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .opacity(imageOpacity)
            } else {
                tint.opacity(0.15)
                Image(systemName: symbol)
                    .font(.title2)
                    .foregroundStyle(tint)
            }
        }
        .frame(width: 64, height: 64)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityHidden(true)
    }
}

/// A free slot on a day page.
struct EmptySlotCard: View {
    let slot: MealType
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label("Add \(slot.rawValue)", systemImage: "plus")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 56)
                .background(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(.tertiary, style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Slot name above a card ("Breakfast" with its symbol).
struct SlotLabel: View {
    let type: MealType

    var symbol: String {
        switch type {
        case .breakfast: return "sunrise"
        case .lunch: return "sun.max"
        case .dinner: return "moon.stars"
        case .snack: return "carrot"
        }
    }

    var body: some View {
        Label(type.rawValue, systemImage: symbol)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.secondary)
            .textCase(.uppercase)
            .padding(.leading, 4)
    }
}
