//
//  MealSlotTests.swift
//  KitchenOSTests
//

import Foundation
import Testing
import SwiftData
@testable import KitchenOS

@MainActor
struct MealSlotTests {
    let context: ModelContext
    let start = Calendar.current.startOfDay(for: Date())

    init() throws {
        let schema = Schema(versionedSchema: CurrentSchema.self)
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true))
        context = ModelContext(container)
    }

    private func days() -> [Day] { (try? context.fetch(FetchDescriptor<Day>())) ?? [] }

    /// A merged duplicate leaves two dinners on one day; the slot shows only one of them.
    private func dayWithTwoDinners() -> Day {
        let day = Day(date: start)
        context.insert(day)
        for title in ["Zucchini", "Apple pie"] {
            let meal = PlannedMeal(type: .dinner, day: day, title: title, cookingType: .eatingOut)
            context.insert(meal)
            day.plannedMeals?.append(meal)
        }
        return day
    }

    @Test func assigningARecipeEditsTheMealTheSlotShows() throws {
        let day = dayWithTwoDinners()
        let recipe = Recipe(title: "Risotto", ingredients: [])
        context.insert(recipe)
        MealSlotEditor.assign(recipe: recipe, snapshot: nil, type: .dinner, date: start, days: days(), in: context)
        #expect(day.meal(for: .dinner)?.recipe === recipe)
        #expect(day.plannedMeals?.count == 1)
    }

    @Test func assigningACustomMealEditsTheMealTheSlotShows() throws {
        let day = dayWithTwoDinners()
        MealSlotEditor.assignCustom(title: "Pizza", cookingType: .takeOut, type: .dinner, date: start, days: days(), in: context)
        #expect(day.meal(for: .dinner)?.displayTitle == "Pizza")
    }

    @Test func anEmptySlotGetsANewMealAndDay() throws {
        let recipe = Recipe(title: "Soup", ingredients: [])
        context.insert(recipe)
        MealSlotEditor.assign(recipe: recipe, snapshot: nil, type: .lunch, date: start, days: days(), in: context)
        #expect(days().count == 1)
        #expect(days()[0].meal(for: .lunch)?.recipe === recipe)
    }

    @Test func hiddenTwinsDontCountForShoppingOrLeftovers() throws {
        let day = Day(date: start)
        context.insert(day)
        let recipe = Recipe(title: "Pasta", ingredients: [Ingredient(id: UUID(), name: "cream", amount: 2, unit: .dl, tags: [])])
        context.insert(recipe)
        for _ in 0..<2 {
            let meal = PlannedMeal(type: .dinner, day: day, recipe: recipe)
            context.insert(meal)
            day.plannedMeals?.append(meal)
        }
        #expect(ShoppingListBuilder.plannedMeals(from: start, in: context).count == 1)
    }
}
