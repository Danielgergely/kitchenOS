import Testing
import SwiftData
import Foundation
@testable import KitchenOS

@MainActor
struct ProfilingEngineTests {

    private func makeContext() throws -> ModelContext {
        let container = try ModelContainer(
            for: Recipe.self, Day.self, PlannedMeal.self, UserPreferences.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        return ModelContext(container)
    }

    private func addMeal(_ context: ModelContext, daysFromNow: Int, ingredients: [String],
                         cookingType: CookingType = .homeCooked) {
        let date = Calendar.current.date(byAdding: .day, value: daysFromNow,
                                         to: Calendar.current.startOfDay(for: Date()))!
        let day = Day(date: date)
        context.insert(day)
        let recipe = Recipe(title: "R\(daysFromNow)",
                            ingredients: ingredients.map { Ingredient(id: UUID(), name: $0, tags: []) })
        context.insert(recipe)
        let meal = PlannedMeal(type: .dinner, day: day, recipe: recipe, cookingType: cookingType)
        context.insert(meal)
    }

    @Test func createsProfileAndIgnoresFutureMeals() throws {
        let context = try makeContext()
        addMeal(context, daysFromNow: -2, ingredients: ["Tomatoes", "tomato"])
        addMeal(context, daysFromNow: -3, ingredients: ["tomato"])
        for offset in 1...5 { addMeal(context, daysFromNow: offset, ingredients: ["pizza"]) }

        ProfilingEngine.updateLearnedPreferences(context: context)

        let profiles = try context.fetch(FetchDescriptor<UserPreferences>())
        #expect(profiles.count == 1)
        #expect(profiles[0].favoriteIngredients.first == "Tomato")
        #expect(!profiles[0].favoriteIngredients.contains("Pizza"))
    }

    @Test func keepsEatOutFrequencyTheUserSet() throws {
        let context = try makeContext()
        let profile = UserPreferences(eatOutFrequency: 5)
        context.insert(profile)
        addMeal(context, daysFromNow: -1, ingredients: ["rice"], cookingType: .eatingOut)

        ProfilingEngine.updateLearnedPreferences(context: context)
        #expect(profile.eatOutFrequency == 5)
        #expect(profile.favoriteIngredients.isEmpty)
    }

    @Test func fillsEatOutFrequencyWhenUnset() throws {
        let context = try makeContext()
        for offset in 1...8 { addMeal(context, daysFromNow: -offset, ingredients: [], cookingType: .eatingOut) }
        ProfilingEngine.updateLearnedPreferences(context: context)
        let profile = try #require(try context.fetch(FetchDescriptor<UserPreferences>()).first)
        #expect(profile.eatOutFrequency == 2)
    }
}
