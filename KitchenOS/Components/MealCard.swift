//
//  MealCard.swift
//  KitchenOS
//
//  The meal block: slot colour, title, and the dish on a plate running off the right edge.
//

import SwiftUI

struct MealCard<Actions: View>: View {
    let slot: MealType
    let title: String
    var meta: [String] = []
    var imageData: Data?
    var symbol: PlateSymbol = .system("fork.knife")
    var rating: Int?
    var isCooked = false
    var isLeftover = false
    var votes: VoteChips?
    var sharedVotes: SharedVoteChips?
    /// Dinner gets more room and a bigger title.
    var isHero = false
    /// Shows a Cook button in the block.
    var onCook: (() -> Void)?
    let onTap: () -> Void
    @ViewBuilder var actions: () -> Actions

    private var plate: CGFloat { isHero ? 224 : 144 }
    private var overhang: CGFloat { isHero ? 48 : 26 }
    private var style: BlockStyle { slot.block }

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Button(action: onTap) { content }
                .buttonStyle(.pressable)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isButton)

            if Actions.self != EmptyView.self {
                Menu { actions() } label: {
                    Image(systemName: "ellipsis")
                        .font(.body.weight(.heavy))
                        .foregroundStyle(Theme.ink)
                        .frame(width: 34, height: 34)
                        .background(Theme.card, in: Circle())
                        .frame(width: 48, height: 48)
                        .contentShape(Rectangle())
                }
                .padding(4)
                .accessibilityLabel("Actions for \(title)")
            }
        }
        .overlay(alignment: .bottomLeading) {
            if let onCook {
                Button(action: onCook) { Label("Cook", systemImage: "play.fill") }
                    .buttonStyle(BlockButtonStyle(fill: .white, ink: Color(hex: 0x4A2A80), fullWidth: false, height: 46))
                    .padding(.leading, 20)
                    .padding(.bottom, 18)
                    .accessibilityLabel("Cook \(title)")
            }
        }
        .accessibilityElement(children: .contain)
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(([slot.rawValue] + meta).map { $0.replacingOccurrences(of: " ", with: "\u{a0}") }.joined(separator: " · "))
                .font(.block(.subheadline, .bold))
                .lineLimit(3)
            Spacer(minLength: 4)
            Text(title)
                .font(isHero ? .block(.title, .black) : .block(.title3, .black))
                .lineHeight(.tight)
                .multilineTextAlignment(.leading)
                .lineLimit(3)
                .minimumScaleFactor(0.75)
                .fixedSize(horizontal: false, vertical: true)
            if isCooked || rating != nil || votes != nil || sharedVotes != nil { badges }
            if onCook != nil { Color.clear.frame(height: 48) }
        }
        .foregroundStyle(style.ink)
        .padding(.leading, 20)
        .padding(.vertical, 18)
        .padding(.trailing, plate - overhang + 10)
        .frame(maxWidth: .infinity, minHeight: isHero ? 236 : 132, alignment: .leading)
        .background(alignment: .trailing) {
            Plate(imageData: imageData, symbol: symbol, size: plate, dimmed: isLeftover)
                .foregroundStyle(style.ink)
                .offset(x: overhang)
        }
        .background(style.fill)
        .clipShape(RoundedRectangle(cornerRadius: 32, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 32, style: .continuous))
    }

    private var badges: some View {
        HStack(spacing: 6) {
            if isCooked {
                Label("Cooked", systemImage: "checkmark")
                    .font(.block(.caption, .bold))
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(style.ink.opacity(0.14), in: Capsule())
            }
            if let rating {
                Label("\(rating)", systemImage: "star.fill")
                    .font(.block(.caption, .bold))
                    .accessibilityLabel("\(rating) stars")
            }
            if let votes { votes }
            if let sharedVotes { sharedVotes }
        }
    }
}

/// A free slot: the slot's name inside a dashed outline.
struct EmptySlotCard: View {
    let slot: MealType
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Circle().fill(slot.block.fill).frame(width: 14, height: 14)
                Text(slot.rawValue).font(.block(.headline))
                Spacer()
                Image(systemName: "plus").font(.headline.weight(.heavy))
            }
            .foregroundStyle(Theme.muted)
            .padding(.horizontal, 20)
            .frame(maxWidth: .infinity, minHeight: 64)
            .background {
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .strokeBorder(Theme.outline, style: StrokeStyle(lineWidth: 2, dash: [6, 5]))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .accessibilityLabel("Add \(slot.rawValue)")
    }
}
