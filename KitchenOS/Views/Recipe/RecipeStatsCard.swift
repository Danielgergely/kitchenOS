//
//  RecipeStatsCard.swift
//  KitchenOS
//
//  Created by Daniel Gergely on 3/3/26.
//
import SwiftUI

struct RecipeStatsCard: View {
    let recipe: Recipe

    var body: some View {
        HStack(spacing: 8) {
            stat(recipe.averageRating.map { $0.formatted(.number.precision(.fractionLength(0...1))) } ?? "–", "Rating")
            stat("\(recipe.timesCooked)", "Times cooked")
            stat(recipe.lastCookedDate?.formatted(.dateTime.day().month(.abbreviated)) ?? "–", "Last cooked")
        }
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.block(.title3, .black)).foregroundStyle(Theme.ink).lineLimit(1).minimumScaleFactor(0.6)
            Text(label).font(.block(.caption, .bold)).foregroundStyle(Theme.muted).lineLimit(2).minimumScaleFactor(0.8)
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.raised, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}
