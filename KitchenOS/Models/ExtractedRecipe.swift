//
//  ExtractedRecipe.swift
//  KitchenOS
//
//  Created by Daniel Gergely on 3/7/26.
//
nonisolated struct ExtractedRecipe: Codable, Sendable {
    let title: String?
    let summary: String?
    let instructions: String?
    let prepTime: Int?
    let cookTime: Int?
    let type: String?
    let tags: [String]?
    let ingredients: [ExtractedIngredient]?
    let imageUrl: String?
    /// From JSON-LD `recipeYield` or a "Serves 4" line; the Worker doesn't send it.
    var servings: Int? = nil
}

extension ExtractedRecipe {
    func withImageURL(_ url: String) -> ExtractedRecipe {
        ExtractedRecipe(title: title, summary: summary, instructions: instructions,
                        prepTime: prepTime, cookTime: cookTime, type: type, tags: tags,
                        ingredients: ingredients, imageUrl: url, servings: servings)
    }
}
