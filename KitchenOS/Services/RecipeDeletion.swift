//
//  RecipeDeletion.swift
//  KitchenOS
//
import SwiftData

enum RecipeDeletion {
    /// Deletes a recipe and its ingredients (the relationship only nullifies them).
    /// Planned meals keep the recipe's name, so they don't turn into blank slots.
    static func delete(_ recipe: Recipe, in context: ModelContext) {
        for meal in recipe.plannedMeals ?? [] where (meal.title ?? "").isEmpty {
            meal.title = recipe.title
        }
        for ingredient in recipe.ingredients ?? [] {
            context.delete(ingredient)
        }
        context.delete(recipe)
    }

    static func delete(_ book: RecipeBook, in context: ModelContext) {
        for recipe in book.recipes ?? [] {
            delete(recipe, in: context)
        }
        context.delete(book)
    }

    /// Saves, or undoes every pending change so autosave can't commit half a delete later.
    static func save(_ context: ModelContext) throws {
        do {
            try context.save()
        } catch {
            print("❌ Delete failed, rolled back: \(error)")
            context.rollback()
            throw error
        }
    }
}
