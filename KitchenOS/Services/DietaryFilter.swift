//
//  DietaryFilter.swift
//  KitchenOS
//
//  The one safety check every recommendation passes through (rules, on-device,
//  Ollama, Gemini). Matches whole ingredient words, so "egg" does not hit
//  "eggplant"; per family also DE/FR compound stems, safe phrases and "-free" words.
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
        let rules = rules(allergies: allergies, dislikes: dislikes, diet: diet)
        if rules.isEmpty { return true }
        let texts = (ingredientNames + [title]).map(Text.init)
        return !texts.contains { text in rules.contains { $0.matches(text) } }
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

    /// One ingredient name or title: raw lower-case words (for DE/FR compounds) and
    /// normalized tokens (plural, translation) via IngredientNormalizer.
    private struct Text {
        let words: [String]
        let tokens: [String]
        /// Normalized tokens of each raw word.
        let tokensOfWord: [[String]]

        init(_ raw: String) {
            words = DietaryFilter.words(raw)
            tokensOfWord = words.map { IngredientNormalizer.canonicalKey($0).split(separator: " ").map(String.init) }
            tokens = tokensOfWord.flatMap { $0 }
        }
    }

    /// An allergen family, or a single disliked word. Safety first: when in doubt it matches.
    private struct Rule {
        /// Whole-word phrases, matched on normalized tokens.
        let terms: [String]
        /// Matched inside raw words, for compounds ("Weizenmehl", "Schlagsahne").
        let stems: [String]
        /// Raw words that match only on their own ("ei", "eis").
        let wholeWords: Set<String>
        /// Raw words a stem hits that aren't the allergen ("eisbergsalat", "kokosmilch").
        let exceptions: Set<String>
        /// Phrases whose term isn't this allergen ("coconut milk", "rice flour").
        let safePhrases: [String]
        /// "<word>-free" rules this family out ("dairy-free cheese"); any other "-free" doesn't.
        var freeWords: Set<String>

        private let termTokens: [[String]]
        private let safe: [[String]]
        private let singleTerms: Set<String>

        init(terms: [String], stems: [String] = [], wholeWords: Set<String> = [], exceptions: Set<String> = [],
             safePhrases: [String] = [], freeWords: Set<String> = []) {
            self.terms = terms; self.stems = stems; self.wholeWords = wholeWords; self.exceptions = exceptions
            self.safePhrases = safePhrases; self.freeWords = freeWords
            termTokens = terms.map(DietaryFilter.tokens).filter { !$0.isEmpty }
            safe = safePhrases.map(DietaryFilter.tokens).filter { !$0.isEmpty }
            singleTerms = Set(termTokens.filter { $0.count == 1 }.map { $0[0] })
        }

        func matches(_ text: Text) -> Bool {
            let words = text.tokens
            for term in termTokens where term.count <= words.count {
                for start in 0...(words.count - term.count) where Array(words[start..<start + term.count]) == term {
                    if isNegated(start: start, length: term.count, in: words) { continue }
                    if safe.contains(where: { covers($0, start: start, length: term.count, in: words) }) { continue }
                    return true
                }
            }
            for (index, word) in text.words.enumerated() where !exceptions.contains(word) {
                // Words the token pass already judged (incl. "-free" and safe phrases) stay judged.
                if text.tokensOfWord[index].contains(where: singleTerms.contains) { continue }
                if wholeWords.contains(word) || stems.contains(where: word.contains) { return true }
            }
            return false
        }

        private func isNegated(start: Int, length: Int, in words: [String]) -> Bool {
            let end = start + length
            if end < words.count, words[end] == "free" { return true }
            return start >= 2 && words[start - 1] == "free" && freeWords.contains(words[start - 2])
        }

        private func covers(_ phrase: [String], start: Int, length: Int, in words: [String]) -> Bool {
            guard phrase.count <= words.count else { return false }
            let lowest = max(0, start + length - phrase.count)
            let highest = min(start, words.count - phrase.count)
            guard lowest <= highest else { return false }
            return (lowest...highest).contains { Array(words[$0..<$0 + phrase.count]) == phrase }
        }
    }

    private static func rules(allergies: [String], dislikes: [String], diet: DietaryPreference) -> [Rule] {
        var rules: [Rule] = []
        for entry in allergies {
            let key = phraseKey(entry)
            if key.isEmpty { continue }
            let raw = words(entry).joined(separator: " ")
            if let family = families[key] ?? families[raw] {
                rules += family
                continue
            }
            // Free text ("dairy products", "tree nuts and peanuts"): every family a word or word pair names.
            rules += familiesNamed(in: tokens(entry)) + familiesNamed(in: words(entry))
            // Unknown allergen: also catch it inside compounds ("Sellerie" → "Knollensellerie").
            rules.append(Rule(terms: [key], stems: raw.count >= 4 && !raw.contains(" ") ? [raw] : [],
                              freeWords: Set(tokens(key).suffix(1))))
        }
        for entry in dislikes {
            let key = phraseKey(entry)
            if key.isEmpty { continue }
            rules += families[key] ?? [Rule(terms: [key])]
        }
        switch diet {
        case .vegan: rules += [meat, fish, shellfish, dairy, eggs, Rule(terms: ["honey", "gelatin", "gelatine"], stems: ["gelatine", "honig"])]
        case .vegetarian: rules += [meat, fish, shellfish, Rule(terms: ["gelatin", "gelatine"], stems: ["gelatine"])]
        case .pescatarian: rules += [meat, Rule(terms: ["gelatin", "gelatine"], stems: ["gelatine"])]
        case .none, .keto, .paleo: break
        }
        return rules
    }

    private static func familiesNamed(in words: [String]) -> [Rule] {
        let pairs = zip(words, words.dropFirst()).map { "\($0) \($1)" }
        return (words + pairs).flatMap { word in
            families[word] ?? families.first { word.hasPrefix($0.key) && $0.key.count >= 4 }?.value ?? []
        }
    }

    private static func phraseKey(_ raw: String) -> String {
        tokens(raw).joined(separator: " ")
    }

    private static func words(_ raw: String) -> [String] {
        raw.lowercased()
            .replacingOccurrences(of: "œ", with: "oe")
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
    }

    private static func tokens(_ raw: String) -> [String] {
        words(raw).map { IngredientNormalizer.canonicalKey($0) }
            .flatMap { $0.split(separator: " ").map(String.init) }
    }

    // MARK: - Families (EN, with common DE/FR)

    private static let meat = Rule(
        terms: ["meat", "chicken", "beef", "pork", "lamb", "veal", "turkey", "duck", "goose", "rabbit",
                "venison", "mutton", "bacon", "ham", "sausage", "salami", "prosciutto", "pancetta",
                "chorizo", "steak", "mince", "lard", "fleisch", "huhn", "hähnchen", "poulet", "rindfleisch",
                "schwein", "schweinefleisch", "speck", "schinken", "wurst", "boeuf", "porc", "jambon", "viande", "agneau"],
        stems: ["fleisch", "wurst", "schinken", "speck", "hähnchen", "hühner", "poulet", "schwein", "rinder",
                "lamm", "kalbs", "salami", "chorizo", "bacon", "boeuf", "jambon", "viande", "lardon", "saucisse"])

    private static let fish = Rule(
        terms: ["fish", "salmon", "tuna", "cod", "trout", "anchovy", "sardine", "mackerel", "herring",
                "tilapia", "haddock", "fisch", "lachs", "thunfisch", "poisson", "saumon", "thon"],
        stems: ["fisch", "lachs", "forelle", "kabeljau", "dorsch", "sardelle", "sardine", "hering", "makrele",
                "saumon", "poisson", "anchois", "thon"],
        freeWords: ["fish"])

    private static let shellfish = Rule(
        terms: ["shellfish", "shrimp", "prawn", "crab", "lobster", "mussel", "clam", "oyster", "scallop",
                "squid", "calamari", "crayfish", "garnele", "krabbe", "muschel", "tintenfisch", "crevette"],
        stems: ["garnele", "krabbe", "muschel", "hummer", "languste", "scampi", "krevette", "crevette",
                "tintenfisch", "calamar", "shrimp", "prawn", "homard", "moule", "huître", "auster"],
        freeWords: ["shellfish"])

    private static let dairy = Rule(
        terms: ["dairy", "milk", "cream", "butter", "cheese", "yogurt", "yoghurt", "buttermilk", "whey", "casein",
                "ghee", "curd", "kefir", "mozzarella", "parmesan", "cheddar", "feta", "ricotta", "lactose",
                "mascarpone", "gouda", "brie", "halloumi", "quark", "sahne", "rahm", "joghurt", "crème",
                "creme", "beurre", "fromage", "lait", "yaourt", "ice cream", "gelato"],
        stems: ["milch", "sahne", "rahm", "käse", "kaese", "butter", "joghurt", "jogurt", "yoghurt", "quark",
                "molke", "schmand", "lait", "fromage", "beurre", "crème", "creme", "yaourt", "eiscreme",
                "speiseeis", "vanilleeis", "schokoladeneis", "erdbeereis", "mozzarella", "parmesan", "ricotta",
                "mascarpone", "cheese", "cream"],
        wholeWords: ["eis", "glace"],
        exceptions: ["kokosmilch", "mandelmilch", "hafermilch", "sojamilch", "reismilch", "cashewmilch",
                     "haselnussmilch", "erdnussbutter", "mandelbutter", "kakaobutter", "sheabutter", "kokossahne",
                     "sojasahne", "hafersahne", "sojajoghurt", "kokosjoghurt", "butternut", "butternusskürbis"],
        safePhrases: ["coconut milk", "coconut cream", "coconut yogurt", "coconut butter", "almond milk",
                      "almond butter", "almond yogurt", "oat milk", "oat cream", "oat yogurt", "soy milk",
                      "soya milk", "soy yogurt", "soy cream", "rice milk", "cashew milk", "cashew cream",
                      "hazelnut milk", "peanut butter", "nut butter", "cocoa butter", "shea butter", "vegan butter",
                      "vegan cheese", "plant milk", "plant based milk", "cream of tartar", "butternut squash",
                      "lait de coco", "lait d amande", "lait de soja", "lait d avoine", "beurre de cacahuète",
                      "beurre de cacahuete"],
        freeWords: ["dairy", "milk"])

    /// Lactose intolerance: lactose-free milk is fine, unlike for a milk allergy.
    private static let lactose: Rule = {
        var rule = dairy
        rule.freeWords = ["dairy", "milk", "lactose"]
        return rule
    }()

    private static let eggs = Rule(
        terms: ["egg", "mayonnaise", "mayo", "meringue", "aioli", "oeuf"],
        stems: ["eier", "vollei", "eipulver", "eigelb", "eiweiß", "eiweiss", "eidotter", "eiklar", "rührei", "spiegelei", "hühnerei",
                "wachtelei", "oeuf", "mayonnaise", "meringue"],
        wholeWords: ["ei"],
        freeWords: ["egg"])

    private static let treeNuts = Rule(
        terms: ["nut", "almond", "hazelnut", "walnut", "cashew", "pecan", "pistachio", "macadamia",
                "brazil nut", "pine nut", "chestnut", "marzipan", "praline", "nuss", "mandel",
                "haselnuss", "walnuss", "noix", "amande", "noisette", "nutella", "gianduja"],
        stems: ["nuss", "nüss", "mandel", "pistazie", "pistazi", "cashew", "pekan", "macadamia", "marzipan",
                "praline", "nougat", "noisette", "amande", "noix", "pinienkern", "maroni", "marron"],
        exceptions: ["muskatnuss", "butternuss", "butternusskürbis"],
        freeWords: ["nut"])

    private static let peanuts = Rule(
        terms: ["peanut", "groundnut", "erdnuss", "arachide", "cacahuète", "satay"],
        stems: ["erdnuss", "erdnüss", "arachide", "cacahu", "peanut"],
        freeWords: ["peanut"])

    private static let wheatTerms = ["wheat", "flour", "semolina", "spelt", "couscous", "bulgur", "pasta", "bread",
                                     "noodle", "breadcrumb", "panko", "seitan", "farro", "spaghetti", "penne",
                                     "macaroni", "lasagne", "lasagna", "cracker", "weizen", "dinkel", "brot",
                                     "blé", "pain", "farine", "tortilla", "pizza", "dough", "pastry", "biscuit",
                                     "cake", "cookie", "croissant", "baguette"]
    private static let wheatStems = ["weizen", "dinkel", "mehl", "nudel", "brot", "bröt", "grieß", "griess", "semmel",
                                     "teigwaren", "zwieback", "teig", "kuchen", "keks", "farine", "blé", "semoule",
                                     "épeautre", "pâtes", "spaghetti", "lasagne", "tortellini", "ravioli", "gnocchi",
                                     "knödel", "spätzle", "couscous", "bulgur", "bread", "flour", "wheat", "pasta"]
    private static let glutenFreeFlours = ["rice flour", "rice noodle", "rice pasta", "rice paper", "corn flour",
                                           "corn pasta", "chickpea flour", "chickpea pasta", "lentil pasta",
                                           "almond flour", "coconut flour", "tapioca flour", "cassava flour",
                                           "potato flour", "quinoa pasta", "rice spaghetti", "glass noodle",
                                           "farine de riz", "farine de maïs"]
    private static let glutenFreeWords: Set<String> = ["reismehl", "maismehl", "maisstärke", "kartoffelmehl",
                                                       "kartoffelstärke", "mandelmehl", "kokosmehl", "kichererbsenmehl",
                                                       "reisnudel", "reisnudeln", "glasnudel", "glasnudeln", "reispapier"]

    private static let wheat = Rule(terms: wheatTerms, stems: wheatStems, exceptions: glutenFreeWords,
                                    safePhrases: glutenFreeFlours, freeWords: ["wheat", "gluten"])

    private static let gluten = Rule(
        terms: wheatTerms + ["gluten", "barley", "rye", "malt", "oat", "orge", "seigle", "gerste", "roggen"],
        stems: wheatStems + ["gerste", "roggen", "malz", "hafer", "orge", "seigle", "avoine"],
        exceptions: glutenFreeWords,
        safePhrases: glutenFreeFlours,
        freeWords: ["gluten"])

    private static let soy = Rule(terms: ["soy", "soya", "tofu", "tempeh", "edamame", "miso"],
                                  stems: ["soja", "tofu", "tempeh", "miso"], freeWords: ["soy", "soya"])

    private static let sesame = Rule(terms: ["sesame", "tahini"], stems: ["sesam", "tahin"], freeWords: ["sesame"])

    /// Families keyed by the normalized word the user typed (EN, or a raw DE/FR word).
    private static let families: [String: [Rule]] = {
        var result: [String: [Rule]] = [
            "nut": [treeNuts, peanuts], "tree nut": [treeNuts], "peanut": [peanuts],
            "dairy": [dairy], "milk": [dairy], "lactose": [lactose],
            "gluten": [gluten], "wheat": [wheat],
            "shellfish": [shellfish], "seafood": [shellfish, fish], "fish": [fish],
            "egg": [eggs], "soy": [soy], "soya": [soy], "sesame": [sesame],
        ]
        let aliases: [String: String] = [
            "nuss": "nut", "nüsse": "nut", "nusse": "nut", "noix": "nut", "fruits à coque": "nut",
            "schalenfrüchte": "tree nut", "baumnuss": "tree nut", "baumnüsse": "tree nut",
            "erdnuss": "peanut", "erdnüsse": "peanut", "arachide": "peanut", "cacahuète": "peanut",
            "milch": "milk", "milchprodukte": "dairy", "lait": "milk", "laitier": "dairy",
            "laktose": "lactose",
            "weizen": "wheat", "blé": "wheat", "glutenunverträglichkeit": "gluten", "glutenintoleranz": "gluten",
            "zöliakie": "gluten", "coeliac": "gluten", "celiac": "gluten", "laktoseintoleranz": "lactose",
            "ei": "egg", "eier": "egg", "oeuf": "egg", "oeufs": "egg",
            "fisch": "fish", "poisson": "fish", "meeresfrüchte": "seafood", "schalentiere": "shellfish",
            "krustentiere": "shellfish", "fruits de mer": "seafood", "crustacés": "shellfish",
            "soja": "soy", "sesam": "sesame", "sésame": "sesame",
        ]
        for (alias, key) in aliases { result[alias] = result[key] }
        return result
    }()
}
