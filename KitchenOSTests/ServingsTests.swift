//
//  ServingsTests.swift
//  KitchenOSTests
//
//  Recipe servings × meal people × "make extra" in shopping and cooking, and
//  servings coming in from imports and transfers.
//

import Foundation
import Testing
import SwiftData
@testable import KitchenOS

@MainActor
struct ServingsTests {

    let context: ModelContext
    let now = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 21, hour: 10))!

    init() throws {
        let schema = Schema(versionedSchema: CurrentSchema.self)
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true))
        context = ModelContext(container)
    }

    private func meal(servings: Int?, people: Int?, extra: Bool = false,
                      _ ingredients: [(String, Double, KitchenOS.Unit)]) -> PlannedMeal {
        let recipe = Recipe(title: "R", ingredients: ingredients.map {
            Ingredient(id: UUID(), name: $0.0, amount: $0.1, unit: $0.2, tags: [])
        })
        recipe.servings = servings
        context.insert(recipe)
        let day = Day(date: now)
        context.insert(day)
        let meal = PlannedMeal(type: .dinner, day: day, guestCount: people, recipe: recipe)
        meal.makesExtra = extra
        context.insert(meal)
        return meal
    }

    @Test func scaleRule() {
        #expect(PantryCooking.scale(servings: nil, people: nil, makesExtra: false) == 1)
        #expect(PantryCooking.scale(servings: 4, people: nil, makesExtra: false) == 1)
        #expect(PantryCooking.scale(servings: nil, people: 6, makesExtra: false) == 1)
        #expect(PantryCooking.scale(servings: 4, people: 2, makesExtra: false) == 0.5)
        #expect(PantryCooking.scale(servings: 4, people: 2, makesExtra: true) == 1)
        #expect(PantryCooking.scale(servings: nil, people: nil, makesExtra: true) == 2)
        #expect(PantryCooking.scale(servings: 0, people: 3, makesExtra: false) == 1)
    }

    @Test func shoppingNeedsUseServingsPeopleAndExtra() {
        let half = meal(servings: 4, people: 2, [("cream", 200, .ml)])
        let doubled = meal(servings: 2, people: 2, extra: true, [("onion", 1, .piece)])
        let needs = ShoppingListBuilder.needs(for: [half, doubled])
        #expect(needs.first { $0.name == "cream" }?.amount == 100)
        #expect(needs.first { $0.name == "onion" }?.amount == 2)
    }

    @Test func cookingDeductsTheScaledAmount() throws {
        let cream = PantryStock.add(PantryAddition(name: "cream", amount: 500, unit: .ml), in: context, now: now)
        let cooked = meal(servings: 2, people: 6, [("cream", 100, .ml)])
        let record = try #require(PantryCooking.cook(cooked, in: context, now: now))
        #expect(cream.amount == 200)
        #expect(record.used.first?.amount == 300)
    }

    @Test func recipeYieldShapes() {
        #expect(RecipeJSONLDExtractor.servings(fromYield: 4) == 4)
        #expect(RecipeJSONLDExtractor.servings(fromYield: "6 servings") == 6)
        #expect(RecipeJSONLDExtractor.servings(fromYield: ["4", "4 portions"]) == 4)
        #expect(RecipeJSONLDExtractor.servings(fromYield: "Serves 2-3") == 2)
        #expect(RecipeJSONLDExtractor.servings(fromYield: "a crowd") == nil)
        #expect(RecipeJSONLDExtractor.servings(fromYield: 0) == nil)
        #expect(RecipeJSONLDExtractor.servings(fromYield: nil) == nil)
    }

    @Test func jsonLDPageCarriesServings() throws {
        let html = """
        <script type="application/ld+json">{"@type":"Recipe","name":"Soup","recipeYield":["4","4 servings"],
        "recipeIngredient":["200 ml cream"],"recipeInstructions":"Cook."}</script>
        """
        let extracted = try #require(RecipeJSONLDExtractor.extract(fromHTML: html))
        #expect(extracted.servings == 4)
        #expect(RecipeMapper.extractedRecipeToRecipe(extracted, availableTags: []).servings == 4)
    }

    @Test func plainTextServings() {
        #expect(RecipeTextParser.servings(in: "Pasta\nServes 4\n200 g pasta") == 4)
        #expect(RecipeTextParser.servings(in: "Für 6 Personen") == 6)
        #expect(RecipeTextParser.servings(in: "Pour 2 dl de lait") == nil)
        #expect(RecipeTextParser.servings(in: "2 Portionen") == 2)
    }

    @Test func transferRoundTripKeepsServingsAndOldJSONDecodes() throws {
        let recipe = Recipe(title: "R")
        recipe.servings = 3
        let data = try JSONEncoder().encode(TransferRecipe(recipe).withoutImages())
        #expect(try JSONDecoder().decode(TransferRecipe.self, from: data).makeRecipe().servings == 3)

        let old = #"{"title":"R","summary":"","instructions":"","typeRawValue":"Main Dish","prepTime":0,"cookTime":0,"ingredients":[],"tags":[]}"#
        #expect(try JSONDecoder().decode(TransferRecipe.self, from: Data(old.utf8)).servings == nil)
    }
}
