//
//  DataExchangeTests.swift
//  KitchenOSTests
//

import Foundation
import Testing
import SwiftData
@testable import KitchenOS

@MainActor
struct DataExchangeTests {
    let container: ModelContainer
    let context: ModelContext

    init() throws {
        container = try ModelContainer(
            for: Schema(versionedSchema: SchemaV1.self),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        context = ModelContext(container)
    }

    private func recipe(_ title: String, image: Data? = nil) -> Recipe {
        let ingredient = Ingredient(id: UUID(), name: "Flour", amount: 200, unit: .g, image: image, tags: [])
        return Recipe(title: title, summary: "s", instructions: "i", image: image, ingredients: [ingredient])
    }

    @Test func planSnapshotHasNoImageBytes() throws {
        let r = recipe("Pancakes", image: Data(repeating: 7, count: 50_000))
        context.insert(r)

        let data = try #require(DataExchangeService.planSnapshot(r))
        let transfer = try #require(TransferRecipe.decode(from: data))
        #expect(transfer.title == "Pancakes")
        #expect(transfer.imageData == nil)
        #expect(transfer.ingredients.first?.imageData == nil)
        #expect(data.count < 5_000)

        // Snapshots written by older builds (with image bytes) still decode.
        let old = try #require(DataExchangeService.snapshotRecipe(r))
        #expect(TransferRecipe.decode(from: old)?.imageData?.count == 50_000)
    }

    // MARK: - Deletion

    @Test func deletingRecipeRemovesIngredientsAndKeepsMealName() throws {
        let r = recipe("Lasagne")
        let day = Day(date: Date())
        let meal = PlannedMeal(type: .dinner, day: day, recipe: r)
        context.insert(r); context.insert(day); context.insert(meal)
        try context.save()

        RecipeDeletion.delete(r, in: context)
        try RecipeDeletion.save(context)

        #expect(try context.fetch(FetchDescriptor<Recipe>()).isEmpty)
        #expect(try context.fetch(FetchDescriptor<Ingredient>()).isEmpty)
        let kept = try #require(try context.fetch(FetchDescriptor<PlannedMeal>()).first)
        #expect(kept.recipe == nil)
        #expect(kept.displayTitle == "Lasagne")
    }

    @Test func deletingBookRemovesItsRecipesAndIngredients() throws {
        let book = RecipeBook(title: "Book")
        let r1 = recipe("A"), r2 = recipe("B")
        context.insert(book); context.insert(r1); context.insert(r2)
        r1.book = book; r2.book = book
        try context.save()

        RecipeDeletion.delete(book, in: context)
        try RecipeDeletion.save(context)

        #expect(try context.fetch(FetchDescriptor<RecipeBook>()).isEmpty)
        #expect(try context.fetch(FetchDescriptor<Recipe>()).isEmpty)
        #expect(try context.fetch(FetchDescriptor<Ingredient>()).isEmpty)
    }
}
