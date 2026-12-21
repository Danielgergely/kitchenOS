//
//  DietaryFilter.swift
//  KitchenOS
//
//  The one safety check every recommendation passes through (rules, on-device,
//  Ollama, Gemini). Matches whole ingredient words, not substrings, so "egg"
//  does not hit "eggplant", and expands allergen families ("nuts" -> almond...).
//  Keto and paleo are not enforced: they depend on amounts, not ingredients.
//

import Foundation

enum DietaryFilter {

    // MARK: - Public

    static func isAllowed(_ recipe: Recipe, preferences: UserPreferences) -> Bool {
        isAllowed(
            title: recipe.title,
            ingredientNames: (recipe.ingredients ?? []).map { $0.name },
            allergies: preferences.allergies,
            dislikes: preferences.dislikedIngredients,
            diet: preferences.dietaryPreferences
        )
    }

    static func isAllowed(
        title: String,
        ingredientNames: [String],
        allergies: [String],
        dislikes: [String],
        diet: DietaryPreference
    ) -> Bool {
        let banned = bannedTerms(allergies: allergies, dislikes: dislikes, diet: diet)
        if banned.isEmpty { return true }
        return !(ingredientNames + [title]).contains { containsAny(of: banned, in: tokens($0)) }
    }

    static func safeRecipes(_ recipes: [Recipe], preferences: UserPreferences) -> [Recipe] {
        recipes.filter { isAllowed($0, preferences: preferences) }
    }

    /// Drops results whose recipe is unsafe or not in the library (hallucinated id).
    static func filter(
        _ results: [LibraryRecommendationResult],
        recipes: [Recipe],
        preferences: UserPreferences
    ) -> [LibraryRecommendationResult] {
        let safeIds = Set(safeRecipes(recipes, preferences: preferences).map { $0.id })
        return results.filter { safeIds.contains($0.recipeId) }
    }

    // MARK: - Matching

    /// Banned terms as token sequences ("wheat flour" -> ["wheat", "flour"]).
    private static func bannedTerms(allergies: [String], dislikes: [String], diet: DietaryPreference) -> [[String]] {
        var phrases: [String] = []
        for entry in allergies + dislikes {
            let key = phraseKey(entry)
            if key.isEmpty { continue }
            phrases.append(key)
            phrases.append(contentsOf: families[key] ?? [])
        }
        switch diet {
        case .vegan: phrases += meat + fish + shellfish + dairy + eggs + ["honey", "gelatin"]
        case .vegetarian: phrases += meat + fish + shellfish + ["gelatin"]
        case .pescatarian: phrases += meat + ["gelatin"]
        case .none, .keto, .paleo: break
        }
        return Set(phrases).map { tokens($0) }.filter { !$0.isEmpty }
    }

    private static func phraseKey(_ raw: String) -> String {
        tokens(raw).joined(separator: " ")
    }

    private static func containsAny(of banned: [[String]], in words: [String]) -> Bool {
        for term in banned where term.count <= words.count {
            for start in 0...(words.count - term.count) where Array(words[start..<start + term.count]) == term {
                let before = start > 0 ? words[start - 1] : nil
                let after = start + term.count < words.count ? words[start + term.count] : nil
                // "dairy-free", "coconut milk", "almond butter" are not the allergen.
                if after == "free" { continue }
                if let before, before == "free" || notTheAllergen.contains(before) { continue }
                return true
            }
        }
        return false
    }

    /// Lowercased words, each normalized (plural, translation) via IngredientNormalizer.
    private static func tokens(_ raw: String) -> [String] {
        let words = raw.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
        return words.map { IngredientNormalizer.canonicalKey($0) }
            .flatMap { $0.split(separator: " ").map(String.init) }
    }

    // MARK: - Word lists (EN, with common DE/FR)

    private static let notTheAllergen: Set<String> = [
        "coconut", "almond", "soy", "soya", "oat", "rice", "peanut", "cocoa", "shea", "cashew",
        "corn", "chickpea", "potato", "tapioca", "buckwheat", "cassava", "hazelnut", "vegan", "plant"
    ]

    private static let meat = [
        "meat", "chicken", "beef", "pork", "lamb", "veal", "turkey", "duck", "goose", "rabbit",
        "venison", "mutton", "bacon", "ham", "sausage", "salami", "prosciutto", "pancetta",
        "chorizo", "steak", "mince", "lard", "fleisch", "huhn", "hähnchen", "poulet", "rindfleisch", "schwein", "schweinefleisch", "speck", "schinken", "wurst", "boeuf",
        "porc", "jambon", "viande", "agneau"
    ]
    private static let fish = [
        "fish", "salmon", "tuna", "cod", "trout", "anchovy", "sardine", "mackerel", "herring",
        "tilapia", "haddock", "fisch", "lachs", "thunfisch", "poisson", "saumon", "thon"
    ]
    private static let shellfish = [
        "shellfish", "shrimp", "prawn", "crab", "lobster", "mussel", "clam", "oyster", "scallop",
        "squid", "calamari", "crayfish", "garnele", "krabbe", "muschel", "tintenfisch", "crevette"
    ]
    private static let dairy = [
        "milk", "cream", "butter", "cheese", "yogurt", "yoghurt", "buttermilk", "whey", "casein",
        "ghee", "curd", "kefir", "mozzarella", "parmesan", "cheddar", "feta", "ricotta",
        "mascarpone", "gouda", "brie", "halloumi", "quark", "sahne", "rahm", "joghurt", "crème",
        "creme", "beurre", "fromage"
    ]
    private static let eggs = ["egg", "mayonnaise"]
    private static let treeNuts = [
        "nut", "almond", "hazelnut", "walnut", "cashew", "pecan", "pistachio", "macadamia",
        "brazil nut", "pine nut", "chestnut", "marzipan", "praline", "nuss", "mandel",
        "haselnuss", "walnuss", "noix", "amande", "noisette"
    ]
    private static let peanuts = ["peanut", "groundnut", "erdnuss", "arachide", "cacahuète"]
    private static let gluten = [
        "gluten", "wheat", "flour", "pasta", "bread", "couscous", "barley", "rye", "spelt",
        "semolina", "bulgur", "noodle", "breadcrumb", "panko", "seitan", "farro", "malt",
        "spaghetti", "penne", "macaroni", "lasagne", "lasagna", "cracker", "weizen", "gerste",
        "roggen", "dinkel", "brot", "blé", "pain"
    ]

    /// Allergen family keyed by the normalized word the user typed.
    private static let soy = ["soy", "soya", "tofu", "tempeh", "edamame", "miso"]

    /// Allergen family keyed by the normalized (singular) word the user typed.
    private static let families: [String: [String]] = [
        "nut": treeNuts + peanuts, "tree nut": treeNuts, "peanut": peanuts,
        "dairy": dairy, "lactose": dairy, "milk": dairy,
        "gluten": gluten,
        "wheat": ["wheat", "flour", "semolina", "spelt", "couscous", "bulgur", "pasta", "bread"],
        "shellfish": shellfish, "seafood": shellfish + fish, "fish": fish,
        "egg": eggs, "soy": soy, "soya": soy, "sesame": ["sesame", "tahini"]
    ]
}
