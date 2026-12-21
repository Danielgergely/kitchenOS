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
            // 1. Average Rating Stat
            StatItem(
                icon: "star.fill",
                color: .yellow,
                value: formattedRating,
                label: "Average Rating"
            )
            
            Divider()
                .frame(height: 40)
            
            // 2. Times Cooked Stat
            StatItem(
                icon: "flame.fill",
                color: .orange,
                value: "\(recipe.timesCooked)",
                label: "Times Cooked"
            )
            
            Divider()
                .frame(height: 40)
            
            // 3. Last Cooked Stat
            StatItem(
                icon: "calendar.badge.clock",
                color: .blue,
                value: formattedDate,
                label: "Last Cooked"
            )
        }
        .padding(.vertical, 16)
        .padding(.horizontal, 12)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
    
    private var formattedRating: String {
        if let rating = recipe.averageRating {
            return String(format: "%.1f", rating)
        } else {
            return "-"
        }
    }
    
    private var formattedDate: String {
        guard let date = recipe.lastCookedDate else { return "–" }
        return date.formatted(.dateTime.day().month(.abbreviated))
    }
}

// MARK: - Subcomponent for individual stats
private struct StatItem: View {
    let icon: String
    let color: Color
    let value: String
    let label: String
    
    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .foregroundStyle(color)
                    .font(.title3)
                
                Text(value)
                    .font(.title3.bold())
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}
