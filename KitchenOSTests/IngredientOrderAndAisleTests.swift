//
//  IngredientOrderAndAisleTests.swift
//  KitchenOSTests
//

import Foundation
import SwiftData
import Testing
@testable import KitchenOS

@MainActor
struct IngredientOrderAndAisleTests {
    private func ingredient(_ name: String) -> Ingredient { Ingredient(id: UUID(), name: name, tags: []) }

    @Test func ingredientsKeepTheirOrderAfterSavingAndReopening() throws {
        let schema = Schema(versionedSchema: CurrentSchema.self)
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        let names = ["Rice", "Chickpeas", "Spinach", "Apples", "Milk", "Zucchini", "Basil"]
        let writer = ModelContext(container)
        let recipe = Recipe(title: "Mix", ingredients: names.map(ingredient))
        writer.insert(recipe)
        try writer.save()

        let read = try #require(try ModelContext(container).fetch(FetchDescriptor<Recipe>()).first)
        #expect(read.orderedIngredients.map(\.name) == names)
        #expect(TransferRecipe(read).ingredients.map(\.name) == names)
        #expect(TransferRecipe(read).makeRecipe().orderedIngredients.map(\.name) == names)
    }

    @Test func recipesWithoutPositionsSortByName() {
        let recipe = Recipe(title: "Old", ingredients: ["Salt", "Flour", "Milk"].map(ingredient))
        for item in recipe.ingredients ?? [] { item.position = nil }
        #expect(recipe.orderedIngredients.map(\.name) == ["Flour", "Milk", "Salt"])
    }

    @Test(arguments: [
        ("Canned tomatoes", KitchenOS.Category.cannedFoodsAndSoups), ("Tomatoes", .produce), ("Pelati", .cannedFoodsAndSoups),
        ("Tomato paste", .cannedFoodsAndSoups), ("Coconut milk", .cannedFoodsAndSoups), ("Canned corn", .cannedFoodsAndSoups),
        ("Eggplant", .produce), ("Butternut squash", .produce), ("Sellerie", .produce), ("Peanut butter", .saucesAndCondiments),
        ("Eggs", .diary), ("Butter", .diary), ("Frozen peas", .frozenFoods), ("Salt", .spicesAndSeasonings),
    ])
    func aisle(name: String, expected: KitchenOS.Category) {
        #expect(PantryExpiry.guessCategory(name) == expected)
    }
}
