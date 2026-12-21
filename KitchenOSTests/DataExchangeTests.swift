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
            for: Schema(versionedSchema: CurrentSchema.self),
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

    // MARK: - Import

    private func exported(_ recipes: [Recipe], books: [RecipeBook]) throws -> TransferBackup {
        let url = try #require(DataExchangeService.generateExportFile(from: recipes, books: books, filename: "test-\(UUID()).json"))
        defer { try? FileManager.default.removeItem(at: url) }
        return try JSONDecoder().decode(TransferBackup.self, from: Data(contentsOf: url))
    }

    private func seedLibrary() throws -> (RecipeBook, [Recipe]) {
        let book = RecipeBook(title: "Italian")
        let tag = Tag(name: "Quick", icon: "bolt")
        let a = recipe("Pasta"), b = recipe("Pizza"), solo = recipe("Soup")
        [a, b, solo].forEach { context.insert($0) }
        context.insert(book); context.insert(tag)
        a.book = book; b.book = book
        a.tags = [tag]
        try context.save()
        return (book, [a, b, solo])
    }

    @Test func exportImportRoundTrip() throws {
        let (book, recipes) = try seedLibrary()
        let backup = try exported(recipes, books: [book])

        let target = try ModelContainer(
            for: Schema(versionedSchema: CurrentSchema.self),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let targetContext = ModelContext(target)
        try DataExchangeService.executeImport(backup: backup, context: targetContext, overwrite: false)

        let imported = try targetContext.fetch(FetchDescriptor<Recipe>())
        #expect(Set(imported.map(\.title)) == ["Pasta", "Pizza", "Soup"])
        let pasta = try #require(imported.first { $0.title == "Pasta" })
        #expect(pasta.book?.title == "Italian")
        #expect(pasta.book?.id == book.id)
        #expect((pasta.tags ?? []).map(\.name) == ["Quick"])
        #expect(pasta.ingredients?.first?.name == "Flour")
        #expect(imported.first { $0.title == "Soup" }?.book == nil)
        #expect(try targetContext.fetch(FetchDescriptor<Ingredient>()).count == 3)

        // Importing the same file again without overwrite adds nothing.
        try DataExchangeService.executeImport(backup: backup, context: targetContext, overwrite: false)
        #expect(try targetContext.fetch(FetchDescriptor<Recipe>()).count == 3)
    }

    @Test func overwriteReplacesWithoutDuplicatesOrLosingPlannedMeals() throws {
        let (book, recipes) = try seedLibrary()
        let backup = try exported(recipes, books: [book])

        let pasta = recipes[0]
        pasta.title = "Pasta (edited)"
        let day = Day(date: Date())
        let meal = PlannedMeal(type: .dinner, day: day, recipe: pasta)
        context.insert(day); context.insert(meal)
        try context.save()

        try DataExchangeService.executeImport(backup: backup, context: context, overwrite: true)

        let all = try context.fetch(FetchDescriptor<Recipe>())
        #expect(all.count == 3)
        #expect(Set(all.map(\.title)) == ["Pasta", "Pizza", "Soup"])
        #expect(try context.fetch(FetchDescriptor<Ingredient>()).count == 3)
        #expect(try context.fetch(FetchDescriptor<RecipeBook>()).count == 1)
        let plannedMeal = try #require(try context.fetch(FetchDescriptor<PlannedMeal>()).first)
        #expect(plannedMeal.recipe?.title == "Pasta")
    }

    @Test func duplicateIdsDoNotCrash() throws {
        let id = UUID()
        context.insert(RecipeBook(id: id, title: "One"))
        context.insert(RecipeBook(id: id, title: "Two"))
        try context.save()

        let tBook = TransferRecipeBook(id: id, title: "Restored", icon: "folder", imageData: nil)
        let tRecipe = TransferRecipe(title: "R", summary: "", instructions: "", imageData: nil, typeRawValue: FoodType.mainDish.rawValue,
                                     prepTime: 0, cookTime: 0, ingredients: [], tags: [], bookId: id)
        let backup = TransferBackup(books: [tBook, tBook], recipes: [tRecipe, tRecipe])

        try DataExchangeService.executeImport(backup: backup, context: context, overwrite: true)

        #expect(try context.fetch(FetchDescriptor<Recipe>()).count == 1)
        #expect(try context.fetch(FetchDescriptor<RecipeBook>()).contains { $0.title == "Restored" })
    }
}
