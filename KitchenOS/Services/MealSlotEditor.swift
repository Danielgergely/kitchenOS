//
//  MealSlotEditor.swift
//  KitchenOS
//
//  Writes into a plan slot. A merged duplicate day can hold two meals in one slot;
//  edits always go to the one `Day.meal(for:)` shows.
//

import Foundation
import SwiftData

enum MealSlotEditor {

    /// The meal the slot shows, created (with its day) when the slot is empty. Hidden twins
    /// go: the edit would change which one `meal(for:)` picks, and the user is replacing the slot.
    static func slotMeal(_ type: MealType, on date: Date, days: [Day], in context: ModelContext) -> PlannedMeal {
        let day: Day
        if let existing = RecordDeduplicator.canonicalDay(in: days, for: date) {
            if let meal = existing.meal(for: type) {
                for twin in existing.plannedMeals ?? [] where twin.type == type && twin !== meal {
                    existing.plannedMeals?.removeAll { $0 === twin }
                    PantryService.shared.mealWillBeDeleted(twin)
                    context.delete(twin)
                }
                return meal
            }
            day = existing
        } else {
            day = Day(date: Calendar.current.startOfDay(for: date))
            context.insert(day)
        }
        let meal = PlannedMeal(type: type, day: day)
        context.insert(meal)
        if !(day.plannedMeals ?? []).contains(where: { $0 === meal }) { day.plannedMeals?.append(meal) }
        return meal
    }

    static func assign(recipe: Recipe, snapshot: Data?, type: MealType, date: Date, days: [Day], in context: ModelContext) {
        let meal = slotMeal(type, on: date, days: days, in: context)
        meal.recipe = recipe
        meal.sharedRecipeData = snapshot
        meal.title = nil
        meal.cookingType = .homeCooked
        meal.historicalRecipeName = recipe.title
        meal.historicalTags = (recipe.tags ?? []).map(\.name)
    }

    static func assignCustom(title: String, cookingType: CookingType, type: MealType, date: Date, days: [Day],
                             in context: ModelContext) {
        let meal = slotMeal(type, on: date, days: days, in: context)
        meal.recipe = nil
        meal.title = title.isEmpty ? cookingType.rawValue : title
        meal.cookingType = cookingType
    }
}

extension PlannedMeal {
    /// False for a hidden twin in a merged slot, so totals don't count it twice.
    var isShownInSlot: Bool { day?.meal(for: type) === self }
}
