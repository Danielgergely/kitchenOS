//
//  DebugSheet.swift
//  KitchenOS
//
//  Opens any sheet straight from a launch argument, for design checks:
//  `-debugSheet planner|picker|recommend|bookEditor|newRecipe|textImport|tags|newTag|preferences|book`.
//

#if DEBUG
import SwiftUI
import SwiftData

struct DebugSheet: View {
    let name: String

    @Query(sort: \Recipe.title) private var recipes: [Recipe]
    @Query private var books: [RecipeBook]
    @State private var tags: [Tag] = []

    var body: some View {
        switch name {
        case "planner": if let recipe = SampleData.showcase(recipes) { MealPlannerSheet(recipe: recipe) }
        case "picker": RecipePickerSheet(onSelectRecipe: { _ in }, onSelectCustomMeal: { _, _ in })
        case "recommend": RecommendationSheet()
        case "bookEditor": RecipeBookEditorSheet(bookToEdit: books.first)
        case "newRecipe": RecipeEditorSheet()
        case "textImport": TextImportSheet { _ in }
        case "tags": TagSelectorSheet(selectedTags: $tags)
        case "newTag": TagCreatorSheet()
        case "preferences": UserPreferencesSheet()
        case "book": if let book = books.first { NavigationStack { RecipeBookDetailView(book: book) } }
        default: Text(name)
        }
    }
}
#endif
