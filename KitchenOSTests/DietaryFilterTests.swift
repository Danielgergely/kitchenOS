import Testing
import SwiftData
import Foundation
@testable import KitchenOS

@MainActor
struct DietaryFilterTests {

    private func ok(_ ingredients: [String], title: String = "Dish", allergies: [String] = [],
                    dislikes: [String] = [], diet: DietaryPreference = .none) -> Bool {
        DietaryFilter.isAllowed(title: title, ingredientNames: ingredients,
                                allergies: allergies, dislikes: dislikes, diet: diet)
    }

    @Test func eggDoesNotHitEggplant() {
        #expect(ok(["eggplant", "tomato"], title: "Eggplant Parmigiana", allergies: ["egg"]))
        #expect(!ok(["2 eggs", "flour"], allergies: ["egg"]))
        #expect(!ok(["Eier"], allergies: ["Eggs"]))
    }

    @Test func peanutVersusNuts() {
        #expect(ok(["almonds"], allergies: ["peanut"]))
        #expect(!ok(["peanuts"], allergies: ["peanut"]))
        #expect(!ok(["peanut butter"], allergies: ["nuts"]))
        #expect(!ok(["chopped walnuts"], allergies: ["nuts"]))
        #expect(!ok(["cashews"], allergies: ["Tree nuts"]))
        #expect(ok(["peanuts"], allergies: ["tree nuts"]))
        #expect(ok(["coconut milk", "nutmeg", "butternut squash"], allergies: ["nuts"]))
        #expect(!ok(["Haselnuss"], allergies: ["nuts"]))
    }

    @Test func dairyFamilyAndPlantMilks() {
        #expect(!ok(["butter"], allergies: ["lactose"]))
        #expect(!ok(["Käse"], allergies: ["dairy"]))
        #expect(!ok(["Greek yogurt"], allergies: ["dairy"]))
        #expect(ok(["coconut milk", "almond butter", "oat milk"], allergies: ["dairy"]))
        #expect(ok(["dairy-free cheese"], allergies: ["dairy"]))
    }

    @Test func glutenFamily() {
        #expect(!ok(["spaghetti"], allergies: ["gluten"]))
        #expect(!ok(["plain flour"], allergies: ["gluten"]))
        #expect(!ok(["Mehl"], allergies: ["gluten"]))
        #expect(ok(["rice flour", "rice noodles", "gluten-free pasta"], allergies: ["gluten"]))
    }

    @Test func shellfishAndDislikes() {
        #expect(!ok(["king prawns"], allergies: ["shellfish"]))
        #expect(ok(["salmon"], allergies: ["shellfish"]))
        #expect(!ok(["Mushrooms"], dislikes: ["mushroom"]))
        #expect(ok(["tomatoes"], dislikes: ["tomato sauce"]))
    }

    @Test func dietRules() {
        #expect(!ok(["chicken breast"], diet: .vegetarian))
        #expect(!ok(["salmon"], diet: .vegetarian))
        #expect(ok(["eggs", "cheese"], diet: .vegetarian))
        #expect(!ok(["eggs"], diet: .vegan))
        #expect(!ok(["honey"], diet: .vegan))
        #expect(!ok(["butter"], diet: .vegan))
        #expect(ok(["peanut butter", "coconut milk", "tofu", "lemon rind"], diet: .vegan))
        #expect(ok(["salmon", "lemon"], diet: .pescatarian))
        #expect(!ok(["bacon"], diet: .pescatarian))
        #expect(ok(["bacon"], diet: .keto))
    }

    @Test func unsafeResultsAreDropped() throws {
        let container = try ModelContainer(for: Recipe.self,
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = ModelContext(container)
        func recipe(_ title: String, _ names: [String]) -> Recipe {
            let r = Recipe(title: title, ingredients: names.map { Ingredient(id: UUID(), name: $0, tags: []) })
            context.insert(r)
            return r
        }
        let safe = recipe("Salad", ["lettuce"])
        let unsafe = recipe("Satay", ["peanuts"])
        let prefs = UserPreferences(allergies: ["peanut"])
        let picks = [safe, unsafe].map { LibraryRecommendationResult(recipeId: $0.id, reason: "x") }
            + [LibraryRecommendationResult(recipeId: UUID(), reason: "made up")]
        let kept = DietaryFilter.filter(picks, recipes: [safe, unsafe], preferences: prefs)
        #expect(kept.map { $0.recipeId } == [safe.id])
    }
}
