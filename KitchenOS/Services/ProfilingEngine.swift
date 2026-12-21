//
//  ProfilingEngine.swift
//  KitchenOS
//
//  Created by Daniel Gergely on 3/9/26.
//
import Foundation
import SwiftData

class ProfilingEngine {
    
    /// Learns implicit preferences from the meals of the last 30 days that already
    /// happened (days before today). Favourites and food-type counts are always
    /// recomputed; `eatOutFrequency` is only filled when the user hasn't set it.
    @MainActor
    static func updateLearnedPreferences(context: ModelContext, now: Date = Date()) {
        let calendar = Calendar.current
        let startOfToday = calendar.startOfDay(for: now)
        let thirtyDaysAgo = calendar.date(byAdding: .day, value: -30, to: startOfToday) ?? startOfToday
        let daysDescriptor = FetchDescriptor<Day>(
            predicate: #Predicate { $0.date >= thirtyDaysAgo && $0.date < startOfToday }
        )

        guard let recentDays = try? context.fetch(daysDescriptor) else { return }
        let recentMeals = recentDays.flatMap { $0.plannedMeals ?? [] }

        if recentMeals.isEmpty { return }

        let existing = (try? context.fetch(FetchDescriptor<UserPreferences>())) ?? []
        let profile: UserPreferences
        if let canonical = RecordDeduplicator.canonicalPreferences(existing) {
            profile = canonical
        } else {
            profile = UserPreferences()
            context.insert(profile)
        }
        
        // 3. Trackers
        var tagCounts: [String: Int] = [:]
        var ingredientCounts: [String: Int] = [:]
        var foodTypeCounts: [String: Int] = [:]
        
        var eatingOutCount = 0
        
        // 4. Crunch the numbers
        for meal in recentMeals {
            if meal.cookingType == .eatingOut {
                eatingOutCount += 1
                continue
            }
            
            guard let recipe = meal.recipe else { continue }
            
            // Tally Food Types
            foodTypeCounts[recipe.type.rawValue, default: 0] += 1
            
            // Tally Tags
            for tag in recipe.tags ?? [] {
                tagCounts[tag.name, default: 0] += 1
            }
            
            // Tally Ingredients
            for ingredient in recipe.ingredients ?? [] {
                let normalized = IngredientNormalizer.canonicalKey(ingredient.name)
                if !normalized.isEmpty { ingredientCounts[normalized, default: 0] += 1 }
            }
        }
        
        // 5. Update Profile
        // Top 5 Tags
        profile.favoriteTags = tagCounts.sorted { ($0.value, $1.key) > ($1.value, $0.key) }
            .prefix(5).map { $0.key }
        
        // Top 10 Ingredients
        profile.favoriteIngredients = ingredientCounts.sorted { ($0.value, $1.key) > ($1.value, $0.key) }
            .prefix(10).map { IngredientNormalizer.displayName($0.key) }
        
        // Food Type Frequencies
        profile.foodTypeFrequencies = foodTypeCounts
        
        // Estimate weekly eating out frequency based on the 4-week (30 days) period
        if profile.eatOutFrequency == nil {
            profile.eatOutFrequency = Int(round(Double(eatingOutCount) / 4.0))
        }
        
        // Save the context
        do { try context.save() } catch { print("⚠️ Profiling save failed: \(error)") }
    }
}
