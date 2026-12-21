//
//  StoreSampleData.swift
//
//  DEBUG-only: `-seedSampleData` shows a fixed Recipe Store listing so the layouts can be checked offline.
//

#if DEBUG
import Foundation

extension SampleData {
    static let storeBooks: [StoreRecipeBook] = {
        func book(_ title: String, _ price: Double, _ id: String?, _ count: Int) -> StoreRecipeBook {
            StoreRecipeBook(id: UUID(), title: title, description: "Seasonal dishes you can cook on a weeknight, with a shopping list for every chapter.",
                            author: "MealOS", price: price, storekitId: id, coverImageUrl: nil, jsonDownloadUrl: nil,
                            isPublished: true, recipeCount: count,
                            previewRecipes: [RecipePreview(title: "Lemon Pasta", timeMinutes: 20, category: "Dinner", imageUrl: nil),
                                             RecipePreview(title: "Tomato Soup", timeMinutes: 30, category: "Lunch", imageUrl: nil)])
        }
        return [book("Pasta Night", 3, "book.pasta_night", 24), book("Sunday Baking", 5, "book.sunday_baking", 18),
                book("Weeknight Basics", 0, nil, 12), book("Wintertime Comfort Food Collection", 4, nil, 30)]
    }()
}
#endif
