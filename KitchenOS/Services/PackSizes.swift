//
//  PackSizes.swift
//  KitchenOS
//
//  Typical Swiss/EU supermarket pack sizes for perishables, keyed by the
//  IngredientNormalizer canonical key. Bundled data like IngredientCatalog; the
//  user's own sizes are kept in UserDefaults. Only perishables are listed: a
//  leftover of rice or flour isn't a problem worth planning around.
//

import Foundation

struct PackSize: Equatable {
    var amount: Double
    var unit: Unit
    /// "bunch", "sheet"… for display; nil shows the amount.
    var label: String? = nil
    /// How long the rest keeps once the pack is open.
    var openedKeepDays: Int
    /// Unopened shelf life; nil falls back to `PantryExpiry.defaultKeepDays`.
    var unopenedKeepDays: Int? = nil
    var category: Category = .diary
    /// g/ml, when IngredientCatalog has none.
    var density: Double? = nil
    /// Grams in one recipe "piece" (a bunch, a stalk, a slice…).
    var gramsPerPiece: Double? = nil

    /// `amount` of `unit` expressed in this pack's unit; nil when it can't be bridged.
    func quantity(_ amount: Double, _ unit: Unit, catalogDensity: Double? = nil) -> Double? {
        if unit == .pack { return amount * self.amount }
        let density = catalogDensity ?? self.density
        if let direct = UnitConverter.convert(amount, from: unit, to: self.unit, density: density) { return direct }
        guard let grams = grams(amount, unit, density: density),
              let perPackUnit = self.grams(1, self.unit, density: density), perPackUnit > 0 else { return nil }
        return grams / perPackUnit
    }

    private func grams(_ amount: Double, _ unit: Unit, density: Double?) -> Double? {
        switch unit.dimension {
        case .mass: return UnitConverter.toBase(amount, unit)
        case .volume: return density.map { UnitConverter.toBase(amount, unit) * $0 }
        case .count: return unit == .pack ? nil : gramsPerPiece.map { amount * $0 }
        }
    }

    /// "250 ml", "8 pieces", "1 bunch (30 g)".
    var description: String {
        let number = amount.formatted(.number.precision(.fractionLength(0...1)))
        let size = unit == .piece ? (amount == 1 ? "1 piece" : "\(number) pieces") : "\(number) \(unit.rawValue)"
        guard let label else { return size }
        return amount == 1 && unit == .piece ? "1 \(label)" : "1 \(label) (\(size))"
    }
}

enum PackSizes {

    /// The user's size wins over the table.
    static func pack(forKey key: String, defaults: UserDefaults = .standard) -> PackSize? {
        if let override = override(forKey: key, defaults: defaults) { return override }
        return table[key]?.pack
    }

    static func builtIn(forKey key: String) -> PackSize? { table[key]?.pack }

    static var keys: [String] { Array(table.keys) }

    /// What actually comes home when `amount` is bought: whole packs, in the pack's unit.
    /// Unchanged for ingredients without a pack size or units that can't be bridged.
    static func purchase(name: String, amount: Double, unit: Unit) -> (amount: Double, unit: Unit) {
        let key = IngredientNormalizer.canonicalKey(name)
        guard let size = pack(forKey: key), size.amount > 0,
              let quantity = size.quantity(amount, unit, catalogDensity: IngredientCatalog.density(forKey: key)),
              quantity > 0 else { return (amount, unit) }
        let packs = (quantity / size.amount - 1e-6).rounded(.up)
        return (max(1, packs) * size.amount, size.unit)
    }

    /// Alias (cleaned, lower case) → canonical key; consulted by IngredientNormalizer.
    static let aliases: [String: String] = {
        var result: [String: String] = [:]
        for (key, entry) in table {
            result[key] = key
            for alias in entry.aliases { result[alias] = key }
        }
        return result
    }()

    // MARK: Overrides

    static let overridesKey = "packSizeOverrides"

    static func override(forKey key: String, defaults: UserDefaults = .standard) -> PackSize? {
        guard let stored = (defaults.dictionary(forKey: overridesKey) as? [String: [String: Any]])?[key],
              let amount = stored["amount"] as? Double, amount > 0,
              let unit = (stored["unit"] as? String).flatMap(Unit.init(rawValue:)) else { return nil }
        var pack = builtIn(forKey: key) ?? PackSize(amount: amount, unit: unit, openedKeepDays: 4)
        if pack.unit != unit { pack.label = nil }
        pack.amount = amount
        pack.unit = unit
        return pack
    }

    /// nil removes the override.
    static func setOverride(_ size: (amount: Double, unit: Unit)?, forKey key: String, defaults: UserDefaults = .standard) {
        var all = defaults.dictionary(forKey: overridesKey) ?? [:]
        if let size, size.amount > 0 {
            all[key] = ["amount": size.amount, "unit": size.unit.rawValue]
        } else {
            all.removeValue(forKey: key)
        }
        defaults.set(all, forKey: overridesKey)
    }

    // MARK: Data

    private struct Entry {
        let pack: PackSize
        let aliases: [String]
    }

    private static func e(_ amount: Double, _ unit: Unit, _ label: String? = nil, opened: Int, unopened: Int? = nil,
                          _ category: Category, density: Double? = nil, perPiece: Double? = nil,
                          _ aliases: [String] = []) -> Entry {
        Entry(pack: PackSize(amount: amount, unit: unit, label: label, openedKeepDays: opened, unopenedKeepDays: unopened,
                             category: category, density: density, gramsPerPiece: perPiece),
              aliases: aliases)
    }

    // Herbs: one bunch ≈ 30 g; a chopped tablespoon ≈ 4 g, hence density 0.27.
    private static let table: [String: Entry] = [
        // Dairy
        "cream": e(250, .ml, opened: 4, unopened: 10, .diary, density: 1.0, [
            "double cream", "heavy cream", "whipping cream", "single cream", "light cream", "cooking cream",
            "vollrahm", "halbrahm", "kochrahm", "saucenrahm", "schlagrahm", "rahm", "sahne", "schlagsahne",
            "kochsahne", "crème entière", "creme entiere", "crème liquide", "creme liquide"]),
        "crème fraîche": e(200, .g, opened: 7, unopened: 14, .diary, density: 1.0, [
            "creme fraiche", "crème fraiche", "creme fraîche", "crème fraîche épaisse"]),
        "sour cream": e(180, .g, opened: 5, unopened: 14, .diary, density: 1.0, [
            "saurer halbrahm", "sauerrahm", "saure sahne", "schmand", "crème acidulée"]),
        "mascarpone": e(250, .g, opened: 4, unopened: 14, .diary, density: 1.0),
        "ricotta": e(250, .g, opened: 3, unopened: 10, .diary, density: 1.0),
        "mozzarella": e(125, .g, "ball", opened: 2, unopened: 10, .diary, perPiece: 125, [
            "mozzarella ball", "buffalo mozzarella", "büffelmozzarella"]),
        "burrata": e(125, .g, "ball", opened: 1, unopened: 5, .diary, perPiece: 125),
        "buttermilk": e(500, .ml, opened: 5, unopened: 10, .diary, density: 1.03, ["buttermilch", "babeurre"]),
        "milk": e(1000, .ml, opened: 4, unopened: 7, .diary, density: 1.03),
        "yogurt": e(500, .g, opened: 5, unopened: 14, .diary, density: 1.03, [
            "plain yogurt", "natural yogurt", "plain yoghurt", "natural yoghurt", "naturjoghurt", "nature joghurt",
            "jogurt nature", "yaourt nature"]),
        "greek yogurt": e(500, .g, opened: 5, unopened: 14, .diary, density: 1.05, [
            "greek yoghurt", "griechischer joghurt", "yaourt grec"]),
        "quark": e(250, .g, opened: 4, unopened: 10, .diary, density: 1.05, [
            "magerquark", "halbfettquark", "speisequark", "fromage blanc"]),
        "cream cheese": e(200, .g, opened: 7, unopened: 21, .diary, density: 1.0, [
            "frischkäse", "philadelphia", "fromage frais", "doppelrahmfrischkäse"]),
        "cottage cheese": e(200, .g, opened: 4, unopened: 10, .diary, density: 1.0, ["hüttenkäse", "körniger frischkäse"]),
        "feta": e(200, .g, opened: 5, unopened: 21, .diary, perPiece: 200, ["feta cheese", "fetakäse"]),
        "halloumi": e(200, .g, opened: 4, unopened: 30, .diary, perPiece: 200),
        "parmesan": e(100, .g, opened: 21, unopened: 30, .diary, density: 0.4, [
            "grated parmesan", "parmigiano", "parmigiano reggiano", "reibkäse", "sbrinz"]),
        "egg": e(6, .piece, opened: 21, unopened: 28, .diary, perPiece: 55),
        // Cans and jars, once opened
        "coconut milk": e(400, .ml, "can", opened: 4, unopened: 365, .cannedFoodsAndSoups, density: 1.0, [
            "kokosmilch", "lait de coco", "coconut milk can"]),
        "coconut cream": e(200, .ml, opened: 4, unopened: 365, .cannedFoodsAndSoups, density: 1.0, [
            "kokoscreme", "kokosnusscreme", "crème de coco"]),
        "passata": e(500, .g, "jar", opened: 5, unopened: 365, .cannedFoodsAndSoups, density: 1.03, [
            "tomato passata", "passierte tomaten", "tomatenpassata", "sieved tomatoes", "pulpe de tomates",
            "coulis de tomates", "tomato puree"]),
        "chopped tomatoes": e(400, .g, "can", opened: 4, unopened: 365, .cannedFoodsAndSoups, density: 1.03, [
            "canned tomatoes", "tinned tomatoes", "diced tomatoes", "gehackte tomaten", "pelati",
            "tomates concassées", "tomates pelées", "dosentomaten"]),
        "chickpeas": e(400, .g, "can", opened: 3, unopened: 365, .pastaRiceAndBeans, density: 0.75, [
            "chickpea", "kichererbsen", "kichererbse", "pois chiches", "garbanzo beans"]),
        "kidney beans": e(400, .g, "can", opened: 3, unopened: 365, .pastaRiceAndBeans, density: 0.75, [
            "kidneybohnen", "red kidney beans", "haricots rouges"]),
        "black beans": e(400, .g, "can", opened: 3, unopened: 365, .pastaRiceAndBeans, density: 0.75, [
            "schwarze bohnen", "haricots noirs"]),
        "pesto": e(190, .g, "jar", opened: 7, unopened: 180, .saucesAndCondiments, density: 1.0, [
            "basil pesto", "pesto genovese", "pesto alla genovese"]),
        "tomato paste": e(200, .g, "tube", opened: 30, unopened: 365, .cannedFoodsAndSoups, density: 1.1, [
            "tomatenmark", "concentré de tomates", "tomato purée concentrate"]),
        // Herbs
        "coriander": e(30, .g, "bunch", opened: 5, .produce, density: 0.27, perPiece: 30, [
            "cilantro", "koriander", "coriandre", "coriander leaves", "korianderblätter", "fresh cilantro"]),
        "parsley": e(30, .g, "bunch", opened: 5, .produce, density: 0.27, perPiece: 30, [
            "flat leaf parsley", "flat-leaf parsley", "italian parsley", "petersilie", "glattblättrige petersilie",
            "persil", "persil plat"]),
        "basil": e(30, .g, "bunch", opened: 4, .produce, density: 0.27, perPiece: 30, [
            "basil leaves", "basilikum", "basilic"]),
        "mint": e(20, .g, "bunch", opened: 5, .produce, density: 0.27, perPiece: 20, [
            "mint leaves", "minze", "pfefferminze", "menthe"]),
        "dill": e(20, .g, "bunch", opened: 5, .produce, density: 0.27, perPiece: 20, ["aneth"]),
        "chives": e(20, .g, "bunch", opened: 5, .produce, density: 0.27, perPiece: 20, [
            "chive", "schnittlauch", "ciboulette"]),
        "rosemary": e(20, .g, "bunch", opened: 10, .produce, density: 0.27, perPiece: 20, [
            "rosmarin", "romarin", "rosemary sprigs"]),
        "sage": e(15, .g, "bunch", opened: 7, .produce, density: 0.27, perPiece: 15, ["salbei", "sauge"]),
        "tarragon": e(15, .g, "bunch", opened: 5, .produce, density: 0.27, perPiece: 15, ["estragon"]),
        "lemongrass": e(2, .piece, opened: 14, .produce, perPiece: 25, ["zitronengras", "citronnelle", "lemongrass stalk"]),
        // Produce
        "spinach": e(250, .g, opened: 3, unopened: 4, .produce, density: 0.1, [
            "baby spinach", "spinach leaves", "spinat", "babyspinat", "blattspinat", "épinards", "epinards",
            "pousses d épinards"]),
        "rocket": e(100, .g, opened: 2, unopened: 4, .produce, density: 0.08, [
            "arugula", "rucola", "roquette"]),
        "lamb's lettuce": e(100, .g, opened: 2, unopened: 4, .produce, [
            "lamb s lettuce", "lambs lettuce", "nüsslisalat", "feldsalat", "mâche", "mache"]),
        "kale": e(200, .g, opened: 4, unopened: 5, .produce, ["grünkohl", "federkohl", "chou kale"]),
        "celery": e(8, .piece, "bunch", opened: 10, unopened: 14, .produce, perPiece: 40, [
            "celery stalk", "celery stick", "celery rib", "stangensellerie", "staudensellerie", "céleri branche"]),
        "spring onion": e(6, .piece, "bunch", opened: 5, unopened: 7, .produce, perPiece: 15, [
            "spring onions", "scallion", "green onion", "frühlingszwiebel", "frühlingszwiebeln",
            "lauchzwiebel", "lauchzwiebeln", "oignon nouveau", "oignons nouveaux", "oignon vert"]),
        "radish": e(10, .piece, "bunch", opened: 5, unopened: 7, .produce, perPiece: 15, [
            "radieschen", "radis"]),
        "mushroom": e(250, .g, opened: 3, unopened: 5, .produce, perPiece: 20, [
            "button mushroom", "champignon", "champignons", "pilze", "brown mushroom", "champignons de paris"]),
        "cherry tomato": e(250, .g, opened: 4, unopened: 6, .produce, perPiece: 15, [
            "cherry tomatoes", "cherrytomaten", "cherry-tomaten", "tomates cerises", "tomate cerise"]),
        "green beans": e(250, .g, opened: 3, unopened: 5, .produce, [
            "green bean", "grüne bohnen", "bohnen", "haricots verts", "string beans"]),
        "bean sprouts": e(200, .g, opened: 2, unopened: 3, .produce, [
            "sojasprossen", "mungobohnensprossen", "pousses de soja"]),
        "asparagus": e(500, .g, opened: 3, unopened: 3, .produce, perPiece: 25, [
            "green asparagus", "white asparagus", "spargel", "grüner spargel", "asperges", "asperge"]),
        "lemon": e(1, .piece, opened: 4, unopened: 21, .produce, perPiece: 100, ["zitrone", "zitronen", "citron"]),
        "lime": e(1, .piece, opened: 4, unopened: 14, .produce, perPiece: 60, ["limette", "limetten", "citron vert"]),
        "avocado": e(1, .piece, opened: 1, unopened: 5, .produce, perPiece: 150, ["avocados", "avocat"]),
        "strawberry": e(250, .g, opened: 2, unopened: 3, .produce, perPiece: 15, ["erdbeere", "erdbeeren", "fraise", "fraises"]),
        "blueberry": e(125, .g, opened: 4, unopened: 6, .produce, density: 0.6, ["heidelbeere", "heidelbeeren", "myrtille", "myrtilles"]),
        "raspberry": e(125, .g, opened: 2, unopened: 3, .produce, density: 0.5, ["himbeere", "himbeeren", "framboise", "framboises"]),
        "salad leaves": e(150, .g, opened: 2, unopened: 4, .produce, [
            "mixed salad", "mixed leaves", "salad mix", "blattsalat", "salatmischung", "mesclun"]),
        "fresh ginger": e(100, .g, opened: 14, unopened: 21, .produce, perPiece: 100, [
            "ginger root", "ingwer", "gingembre frais"]),
        // Meat and fish
        "minced meat": e(500, .g, opened: 1, unopened: 2, .meat, [
            "minced beef", "ground beef", "beef mince", "mince", "hackfleisch", "rindshackfleisch",
            "rinderhack", "gehacktes", "viande hachée", "boeuf haché"]),
        "chicken breast": e(300, .g, opened: 1, unopened: 3, .meat, perPiece: 150, [
            "chicken breasts", "chicken breast fillet", "pouletbrust", "pouletbrüstli", "hähnchenbrust",
            "hühnerbrust", "poitrine de poulet", "blanc de poulet", "filet de poulet"]),
        "bacon": e(150, .g, opened: 5, unopened: 21, .meat, perPiece: 15, [
            "bacon strips", "diced bacon", "speck", "speckwürfel", "speckwürfeli", "lardons", "pancetta",
            "bratspeck", "frühstücksspeck"]),
        "ham": e(150, .g, opened: 3, unopened: 14, .deli, perPiece: 25, [
            "cooked ham", "kochschinken", "schinken", "hinterschinken", "jambon", "jambon cuit"]),
        "prosciutto": e(80, .g, opened: 3, unopened: 21, .deli, perPiece: 15, [
            "parma ham", "rohschinken", "parmaschinken", "jambon cru", "serrano ham"]),
        "smoked salmon": e(100, .g, opened: 2, unopened: 14, .seaFood, perPiece: 20, [
            "räucherlachs", "saumon fumé", "rauchlachs"]),
        "tofu": e(300, .g, "block", opened: 4, unopened: 30, .deli, perPiece: 300, [
            "firm tofu", "naturtofu", "tofu nature"]),
        "chorizo": e(200, .g, opened: 7, unopened: 30, .deli, perPiece: 200),
        // Dough and bread
        "puff pastry": e(1, .piece, "sheet", opened: 2, unopened: 21, .bakery, perPiece: 320, [
            "puff pastry sheet", "rolled puff pastry", "blätterteig", "ausgewallter blätterteig",
            "pâte feuilletée", "pate feuilletee"]),
        "shortcrust pastry": e(1, .piece, "sheet", opened: 2, unopened: 21, .bakery, perPiece: 320, [
            "short crust pastry", "pie crust", "kuchenteig", "mürbeteig", "ausgewallter kuchenteig",
            "pâte brisée", "pate brisee"]),
        "pizza dough": e(1, .piece, "sheet", opened: 2, unopened: 14, .bakery, perPiece: 400, [
            "pizzateig", "pâte à pizza", "pate a pizza"]),
        "tortilla": e(8, .piece, opened: 7, unopened: 30, .bakery, perPiece: 40, [
            "tortillas", "wrap", "wraps", "tortilla wrap", "tortilla wraps", "flour tortilla",
            "weizentortilla", "weizentortillas"]),
        "burger bun": e(4, .piece, opened: 3, unopened: 7, .bakery, perPiece: 60, [
            "burger buns", "hamburger bun", "brioche bun", "burgerbrötchen"]),
        "gnocchi": e(500, .g, opened: 3, unopened: 30, .pastaRiceAndBeans, ["kartoffelgnocchi"]),
        "fresh pasta": e(250, .g, opened: 2, unopened: 14, .pastaRiceAndBeans, [
            "frische pasta", "frische nudeln", "pâtes fraîches", "fresh tagliatelle", "fresh lasagne sheets"]),
        "naan": e(2, .piece, opened: 3, unopened: 14, .bakery, perPiece: 120, ["naan bread", "naanbrot"]),
        "pita": e(4, .piece, opened: 3, unopened: 7, .bakery, perPiece: 70, ["pita bread", "pitabrot", "pain pita"]),
    ]
}
