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

    // MARK: Leaks (unsafe must be excluded; a safe recipe excluded is acceptable)

    @Test(arguments: [
        ("gluten-free almond flour", "nuts"),
        ("sugar-free peanut butter", "peanut"),
        ("sugar-free peanut butter", "nuts"),
        ("dairy-free walnut pesto", "tree nuts"),
        ("peanut-free almond butter", "nuts"),
        ("nut-free peanut sauce", "nuts"),
        ("egg-free mayo with milk", "dairy"),
        ("wheat-free rye bread", "gluten"),
        ("lactose-free milk", "dairy"),
        ("potato bread", "gluten"),
        ("vegan pasta", "gluten"),
        ("corn bread", "gluten"),
        ("oat cookies with wheat flour", "gluten"),
        ("Erdnussbutter", "peanut"),
        ("Erdnussbutter", "nuts"),
        ("Erdnüsse", "peanut"),
        ("Weizenmehl", "gluten"),
        ("Dinkelmehl", "wheat"),
        ("Vollkornbrot", "gluten"),
        ("Eiernudeln", "gluten"),
        ("Paniermehl", "gluten"),
        ("Hartweizengrieß", "gluten"),
        ("Vollmilch", "dairy"),
        ("Schlagsahne", "dairy"),
        ("Sahne", "lactose"),
        ("Kräuterbutter", "dairy"),
        ("Frischkäse", "milk"),
        ("Sauerrahm", "dairy"),
        ("Vanilleeis", "dairy"),
        ("Eis", "dairy"),
        ("Haselnüsse", "nuts"),
        ("gemahlene Mandeln", "tree nuts"),
        ("Walnusskerne", "nuts"),
        ("Pistazien", "nuts"),
        ("Ei", "egg"),
        ("2 Eier", "egg"),
        ("Eigelb", "egg"),
        ("Rührei", "egg"),
        ("Eiernudeln", "egg"),
        ("crème fraîche", "dairy"),
        ("beurre", "dairy"),
        ("lait entier", "dairy"),
        ("fromage râpé", "dairy"),
        ("farine de blé", "gluten"),
        ("jaune d'oeuf", "egg"),
        ("Thunfisch", "fish"),
        ("Garnelen", "shellfish"),
        ("Sojasauce", "soy"),
        ("Sesamöl", "sesame"),
        ("Knollensellerie", "Sellerie"),
        ("Cremefine", "dairy"),
        ("Vollei", "egg"),
        ("cheesecake", "dairy"),
        ("buttercream", "dairy"),
        ("flatbread", "gluten"),
        ("gingerbread", "wheat"),
        ("grated cheese", "dairy products"),
        ("butter", "cow's milk"),
        ("walnuts", "tree nuts and peanuts"),
        ("peanut sauce", "tree nuts and peanuts"),
        ("Haselnüsse", "Nüsse und Erdnüsse"),
        ("Weizenmehl", "Glutenintoleranz"),
    ])
    func unsafeIsExcluded(ingredient: String, allergy: String) {
        #expect(!ok([ingredient], allergies: [allergy]), "\(ingredient) passed a \(allergy) allergy")
    }

    @Test(arguments: [
        ("Eisbergsalat", "egg"),
        ("Reis", "dairy"),
        ("Reismehl", "gluten"),
        ("rice flour", "gluten"),
        ("Kokosmilch", "dairy"),
        ("Hafermilch", "dairy"),
        ("almond milk", "dairy"),
        ("peanut butter", "dairy"),
        ("Erdnussbutter", "dairy"),
        ("dairy-free cheese", "dairy"),
        ("gluten-free pasta", "gluten"),
        ("Muskatnuss", "nuts"),
        ("nutmeg", "nuts"),
        ("eggplant", "egg"),
        ("Zwiebeln", "egg"),
    ])
    func safeStillPasses(ingredient: String, allergy: String) {
        #expect(ok([ingredient], allergies: [allergy]), "\(ingredient) was excluded for \(allergy)")
    }

    @Test func dietsCatchGermanCompounds() {
        #expect(!ok(["Hackfleisch"], diet: .vegetarian))
        #expect(!ok(["Bratwurst"], diet: .vegetarian))
        #expect(!ok(["Räucherlachs"], diet: .vegetarian))
        #expect(!ok(["Vollmilch"], diet: .vegan))
        #expect(!ok(["Eier"], diet: .vegan))
        #expect(ok(["Hafermilch", "Tofu"], diet: .vegan))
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
