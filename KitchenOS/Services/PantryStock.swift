//
//  PantryStock.swift
//  KitchenOS
//
//  Pantry rules without UI or singletons: expiry defaults, adding/merging stock,
//  deducting for a cooked meal (with exact undo) and what's left to buy.
//

import Foundation
import SwiftData

// MARK: - Units

extension UnitConverter {
    /// `amount` of `from` expressed in `to`; mass↔volume only with a density. nil when incompatible.
    static func convert(_ amount: Double, from: Unit, to: Unit, density: Double?) -> Double? {
        if canCombine(from, to) { return toBase(amount, from) / to.baseFactor }
        guard let density, density > 0 else { return nil }
        switch (from.dimension, to.dimension) {
        case (.mass, .volume): return toBase(amount, from) / density / to.baseFactor
        case (.volume, .mass): return toBase(amount, from) * density / to.baseFactor
        default: return nil
        }
    }

    static func rounded(_ value: Double) -> Double { (value * 100).rounded() / 100 }
}

/// The one conversion rule shopping, pantry, cooking and the leftover planner share:
/// catalog density, else the pack's; pieces ↔ mass via the pack's grams per piece;
/// "pack" = the pack size.
enum IngredientUnits {

    static func density(forKey key: String, pack: PackSize? = nil) -> Double? {
        IngredientCatalog.density(forKey: key) ?? (pack ?? PackSizes.pack(forKey: key))?.density
    }

    static func convert(_ amount: Double, from: Unit, to: Unit, key: String) -> Double? {
        let pack = PackSizes.pack(forKey: key)
        return convert(amount, from: from, to: to, density: density(forKey: key, pack: pack), pack: pack)
    }

    static func convert(_ amount: Double, from: Unit, to: Unit, density: Double?, pack: PackSize?) -> Double? {
        if from == to { return amount }
        if from == .pack, let pack, pack.unit != .pack {
            return convert(amount * pack.amount, from: pack.unit, to: to, density: density, pack: pack)
        }
        if to == .pack, let pack, pack.unit != .pack, pack.amount > 0 {
            return convert(amount, from: from, to: pack.unit, density: density, pack: pack).map { $0 / pack.amount }
        }
        if let direct = UnitConverter.convert(amount, from: from, to: to, density: density) { return direct }
        guard let mass = grams(amount, from, density: density, pack: pack),
              let perUnit = grams(1, to, density: density, pack: pack), perUnit > 0 else { return nil }
        return mass / perUnit
    }

    /// Sums two quantities of the same ingredient; keeps `a`'s unit when only the pack bridges them.
    static func combine(_ a: (amount: Double, unit: Unit), _ b: (amount: Double, unit: Unit),
                        key: String) -> (amount: Double, unit: Unit)? {
        let pack = PackSizes.pack(forKey: key)
        let density = density(forKey: key, pack: pack)
        if let merged = UnitConverter.combine(a, b, density: density) { return merged }
        guard let bInA = convert(b.amount, from: b.unit, to: a.unit, density: density, pack: pack) else { return nil }
        return (UnitConverter.rounded(a.amount + bInA), a.unit)
    }

    private static func grams(_ amount: Double, _ unit: Unit, density: Double?, pack: PackSize?) -> Double? {
        switch unit.dimension {
        case .mass: return UnitConverter.toBase(amount, unit)
        case .volume: return density.map { UnitConverter.toBase(amount, unit) * $0 }
        case .count: return unit == .pack ? nil : pack?.gramsPerPiece.map { amount * $0 }
        }
    }
}

// MARK: - Expiry and placement

enum PantryExpiry {

    /// Unopened keep-days when neither the receipt nor the user said otherwise.
    static func defaultKeepDays(category: Category?, area: PantryArea) -> Int {
        switch area {
        case .freezer: return 90
        case .spices: return 730
        case .fridge, .cupboard: break
        }
        switch category {
        case .diary: return 7
        case .meat, .seaFood: return 3
        case .produce, .deli: return 5
        case .bakery, .breadsAndCerials: return 4
        case .frozenFoods: return 90
        case .spicesAndSeasonings: return 730
        default: return area == .fridge ? 7 : 365
        }
    }

    static func defaultArea(for category: Category?) -> PantryArea {
        switch category {
        case .diary, .meat, .seaFood, .deli, .produce: return .fridge
        case .frozenFoods: return .freezer
        case .spicesAndSeasonings: return .spices
        default: return .cupboard
        }
    }

    static func useBy(addedAt: Date, keepDays: Int, calendar: Calendar = .current) -> Date {
        calendar.date(byAdding: .day, value: keepDays, to: calendar.startOfDay(for: addedAt)) ?? addedAt
    }

    /// Catalog and pack sizes first, then keywords (EN/DE/FR, Swiss receipt words included).
    static func guessCategory(_ name: String) -> Category? {
        let key = IngredientNormalizer.canonicalKey(name)
        if let category = IngredientCatalog.category(forKey: key) ?? PackSizes.builtIn(forKey: key)?.category { return category }
        let words = name.lowercased()
            .components(separatedBy: CharacterSet.letters.inverted)
            .filter { !$0.isEmpty }
        let text = words.joined(separator: " ")
        for (category, stems) in keywordTable where stems.contains(where: { stem in
            words.contains { $0.hasPrefix(stem) } || (stem.contains(" ") && text.contains(stem))
        }) {
            return category
        }
        return nil
    }

    // Order matters: "tiefkühl-erbsen" is frozen before it is produce.
    private static let keywordTable: [(Category, [String])] = [
        (.frozenFoods, ["tiefkühl", "tk", "frozen", "glace", "ice cream", "surgel"]),
        (.cannedFoodsAndSoups, ["canned", "tinned", "dosen", "konserve"]),
        // Words that start like another aisle's ("egg", "butter", "sel", "ham").
        (.produce, ["eggplant", "butternut", "selleri"]),
        (.saucesAndCondiments, ["peanut butter", "almond butter", "erdnussbutter"]),
        (.pastaRiceAndBeans, ["butter bean"]),
        (.bakery, ["hamburger bun"]),
        (.spicesAndSeasonings, ["salt", "salz", "sel", "pfeffer", "poivre", "curry", "zimt", "cinnamon",
                                "oregano", "thymian", "thyme", "muskat", "nutmeg", "kreuzkümmel", "cumin",
                                "gewürz", "spice", "paprikapulver", "chilipulver"]),
        (.seaFood, ["fish", "fisch", "lachs", "salmon", "thon", "tuna", "crevette", "shrimp", "poisson", "forelle"]),
        (.meat, ["chicken", "poulet", "huhn", "hähnchen", "beef", "rind", "pork", "schwein", "hack", "mince",
                 "bacon", "speck", "wurst", "sausage", "fleisch", "meat", "steak", "lamm", "kalb", "geschnetzelt",
                 "cervelat", "bratwurst", "viande"]),
        (.deli, ["schinken", "ham", "salami", "jambon", "aufschnitt", "tofu"]),
        (.diary, ["milk", "milch", "cream", "rahm", "sahne", "yogurt", "yoghurt", "joghurt", "jogurt", "quark",
                  "cheese", "käse", "butter", "mozzarella", "gruy", "emmentaler", "parmesan", "lait", "crème",
                  "creme", "fromage", "yaourt", "mascarpone", "ricotta", "feta", "egg", "eier", "oeuf"]),
        (.bakery, ["bread", "brot", "zopf", "gipfeli", "croissant", "baguette", "pain", "brötchen", "toast", "semmel"]),
        (.produce, ["apple", "apfel", "äpfel", "banan", "tomat", "salad", "salat", "onion", "zwiebel", "carrot",
                    "rüebli", "karott", "potato", "kartoffel", "zucchet", "zucchini", "lemon", "zitron", "berry",
                    "beere", "gurke", "cucumber", "spinach", "spinat", "broccoli", "lauch", "leek", "pilz",
                    "mushroom", "champignon", "avocado", "orange", "birne", "pear", "peperoni", "lettuce",
                    "kohl", "cabbage", "knoblauch", "garlic", "ingwer", "ginger", "trauben", "grape", "kiwi",
                    "mango", "fenchel", "sellerie", "celery", "kräuter", "herb", "basilikum", "petersilie"]),
        (.pastaRiceAndBeans, ["pasta", "spaghetti", "penne", "nudel", "reis", "rice", "linsen", "lentil",
                              "bohne", "bean", "kichererbse", "chickpea", "hörnli", "fusilli"]),
        (.bakingItems, ["mehl", "flour", "zucker", "sugar", "backpulver", "hefe", "yeast"]),
        (.oilsAndDressings, ["öl", "oil", "essig", "vinegar", "dressing", "huile"]),
        (.beverages, ["wasser", "water", "saft", "juice", "cola", "mineral", "eistee"]),
    ]

    /// Kept in stock, never deducted; added to the shopping list only once marked out.
    static let defaultStaples: Set<String> = [
        "salt", "pepper", "oil", "olive oil", "flour", "sugar", "vinegar"
    ]

    /// Never on the shopping list and never deducted, whether in the pantry or not.
    static let alwaysAtHome: Set<String> = ["water"]
}

// MARK: - Snapshots (undo)

/// Every stored field of a PantryItem, so undo can restore it exactly or re-create it.
struct PantryItemSnapshot: Equatable {
    let id: UUID
    let name: String
    let normalizedName: String
    let amount: Double
    let unitRaw: String
    let areaRaw: String
    let categoryRaw: String?
    let useBy: Date?
    let isStaple: Bool
    let isOut: Bool
    let addedAt: Date
    let sourceRaw: String

    init(_ item: PantryItem) {
        id = item.id; name = item.name; normalizedName = item.normalizedName
        amount = item.amount; unitRaw = item.unitRaw; areaRaw = item.areaRaw
        categoryRaw = item.categoryRaw; useBy = item.useBy; isStaple = item.isStaple
        isOut = item.isOut; addedAt = item.addedAt; sourceRaw = item.sourceRaw
    }

    func apply(to item: PantryItem) {
        item.id = id; item.name = name; item.normalizedName = normalizedName
        item.amount = amount; item.unitRaw = unitRaw; item.areaRaw = areaRaw
        item.categoryRaw = categoryRaw; item.useBy = useBy; item.isStaple = isStaple
        item.isOut = isOut; item.addedAt = addedAt; item.sourceRaw = sourceRaw
    }

    func makeItem() -> PantryItem {
        let item = PantryItem(name: name, amount: amount, unit: .piece, area: .cupboard)
        apply(to: item)
        return item
    }
}

// MARK: - Adding stock

struct PantryAddition {
    var name: String
    var amount: Double
    var unit: Unit
    var area: PantryArea? = nil
    var category: Category? = nil
    /// The user's date; wins over everything.
    var useBy: Date? = nil
    /// From the receipt AI; ignored when 0 or less.
    var keepDays: Int? = nil
    var isStaple: Bool? = nil
    var source: PantrySource = .manual
}

enum PantryStock {

    static func items(in context: ModelContext) -> [PantryItem] {
        (try? context.fetch(FetchDescriptor<PantryItem>())) ?? []
    }

    static func items(forKey key: String, in context: ModelContext) -> [PantryItem] {
        let descriptor = FetchDescriptor<PantryItem>(predicate: #Predicate { $0.normalizedName == key })
        return (try? context.fetch(descriptor)) ?? []
    }

    static func item(id: UUID, in context: ModelContext) -> PantryItem? {
        var descriptor = FetchDescriptor<PantryItem>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try? context.fetch(descriptor).first
    }

    /// Merges into an item with the same ingredient and a compatible unit, else creates one.
    @discardableResult
    static func add(_ addition: PantryAddition, in context: ModelContext, now: Date = Date()) -> PantryItem {
        let key = IngredientNormalizer.canonicalKey(addition.name)
        let amount = max(addition.amount, 0)
        let category = addition.category ?? PantryExpiry.guessCategory(addition.name)

        if let match = items(forKey: key, in: context).first(where: {
            $0.isOut || $0.amount <= 0
                || IngredientUnits.combine(($0.amount, $0.unit), (amount, addition.unit), key: key) != nil
        }) {
            let newUseBy = useBy(for: addition, area: match.area, category: match.category ?? category, now: now)
            if match.isOut || match.amount <= 0 {
                match.amount = amount
                match.unit = addition.unit
                match.useBy = newUseBy
            } else {
                if let merged = IngredientUnits.combine((match.amount, match.unit), (amount, addition.unit), key: key) {
                    match.amount = merged.amount
                    match.unit = merged.unit
                }
                // The older stock runs out first, so the earlier date stays meaningful.
                if let existing = match.useBy, let newUseBy { match.useBy = min(existing, newUseBy) }
                else { match.useBy = match.useBy ?? newUseBy }
            }
            if let staple = addition.isStaple { match.isStaple = staple }
            match.isOut = false
            return match
        }

        let area = addition.area ?? PantryExpiry.defaultArea(for: category)
        let item = PantryItem(
            name: addition.name.trimmingCharacters(in: .whitespacesAndNewlines),
            amount: amount,
            unit: addition.unit,
            area: area,
            category: category,
            useBy: useBy(for: addition, area: area, category: category, now: now),
            isStaple: addition.isStaple ?? PantryExpiry.defaultStaples.contains(key),
            addedAt: now,
            source: addition.source
        )
        context.insert(item)
        return item
    }

    private static func useBy(for addition: PantryAddition, area: PantryArea, category: Category?, now: Date) -> Date? {
        if let date = addition.useBy { return date }
        let days = (addition.keepDays ?? 0) > 0
            ? addition.keepDays!
            : PantryExpiry.defaultKeepDays(category: category, area: area)
        return PantryExpiry.useBy(addedAt: now, keepDays: days)
    }

    /// Items expiring within `days` days (expired included), soonest first.
    static func useSoon(_ items: [PantryItem], now: Date = Date(), days: Int = 3, calendar: Calendar = .current) -> [PantryItem] {
        guard let limit = calendar.date(byAdding: .day, value: days + 1, to: calendar.startOfDay(for: now)) else { return [] }
        return items
            .filter { !$0.isOut && ($0.useBy.map { $0 < limit } ?? false) }
            .sorted { ($0.useBy ?? .distantFuture) < ($1.useBy ?? .distantFuture) }
    }

    // MARK: Taking stock out

    struct Usage: Equatable {
        var name: String
        var amount: Double
        var unit: Unit
    }

    /// Takes up to `amount` of an ingredient out of non-staple stock, soonest use-by first.
    /// Never below zero; emptied items are deleted. Snapshots of touched items (before the
    /// change) are appended to `snapshots` for undo. Returns what was actually taken.
    @discardableResult
    static func take(name: String, amount: Double, unit: Unit, in context: ModelContext,
                     snapshots: inout [PantryItemSnapshot]) -> Double {
        let key = IngredientNormalizer.canonicalKey(name)
        guard amount > 0, !PantryExpiry.alwaysAtHome.contains(key) else { return 0 }
        let candidates = items(forKey: key, in: context)
            .filter { !$0.isStaple && !$0.isOut && $0.amount > 0 }
            .sorted { ($0.useBy ?? .distantFuture, $0.addedAt) < ($1.useBy ?? .distantFuture, $1.addedAt) }

        var needed = amount
        for item in candidates where needed > 1e-9 {
            guard let available = IngredientUnits.convert(item.amount, from: item.unit, to: unit, key: key),
                  available > 0,
                  let takenInItemUnit = IngredientUnits.convert(min(available, needed), from: unit, to: item.unit, key: key)
            else { continue }
            if !snapshots.contains(where: { $0.id == item.id }) { snapshots.append(PantryItemSnapshot(item)) }
            let taken = min(available, needed)
            needed -= taken
            let leftBase = UnitConverter.toBase(item.amount - takenInItemUnit, item.unit)
            let left = UnitConverter.display(base: max(0, leftBase), like: item.unit)
            if left.amount <= 0 {
                context.delete(item)
            } else {
                item.amount = left.amount
                item.unit = left.unit
            }
        }
        return amount - needed
    }
}

// MARK: - Cooking

struct CookRecord {
    let mealID: PersistentIdentifier
    let snapshots: [PantryItemSnapshot]
    let used: [PantryStock.Usage]
    let cookedAt: Date

    /// "Used 200 ml cream, 2 onion"; nil when nothing came out of the pantry.
    var summary: String? {
        guard !used.isEmpty else { return nil }
        return "Used " + used.map(PantryCooking.describe).joined(separator: ", ")
    }
}

enum PantryCooking {

    /// The one portion rule shopping, cooking and the leftover planner share.
    static func scale(for meal: PlannedMeal) -> Double {
        scale(servings: meal.recipe?.servings, people: meal.guestCount, makesExtra: meal.makesExtra)
    }

    /// People ÷ servings when both are known, else 1 (recipe as written); doubled for "make extra".
    static func scale(servings: Int?, people: Int?, makesExtra: Bool) -> Double {
        var factor = 1.0
        if let servings, servings > 0, let people, people > 0 {
            factor = Double(people) / Double(servings)
        }
        return makesExtra ? factor * 2 : factor
    }

    /// Deducts the meal's recipe from the pantry. nil when it has no recipe or was already cooked.
    static func cook(_ meal: PlannedMeal, in context: ModelContext, now: Date = Date(),
                     scale: Double? = nil) -> CookRecord? {
        guard meal.cookedAt == nil, let recipe = meal.recipe else { return nil }
        let factor = scale ?? self.scale(for: meal)
        var snapshots: [PantryItemSnapshot] = []
        var used: [PantryStock.Usage] = []
        for ingredient in recipe.ingredients ?? [] {
            let taken = PantryStock.take(name: ingredient.name, amount: ingredient.amount * factor,
                                         unit: ingredient.unit, in: context, snapshots: &snapshots)
            if taken > 0 {
                used.append(.init(name: ingredient.name, amount: UnitConverter.rounded(taken), unit: ingredient.unit))
            }
        }
        // An opened pack keeps only so long, whatever the date on it said.
        for snapshot in snapshots {
            guard let item = PantryStock.item(id: snapshot.id, in: context),
                  let size = PackSizes.pack(forKey: item.normalizedName) else { continue }
            let opened = PantryExpiry.useBy(addedAt: now, keepDays: size.openedKeepDays)
            item.useBy = min(item.useBy ?? opened, opened)
        }
        meal.cookedAt = now
        return CookRecord(mealID: meal.persistentModelID, snapshots: snapshots, used: used, cookedAt: now)
    }

    /// Puts every touched item back exactly as it was and clears the meal's cooked mark.
    static func undo(_ record: CookRecord, in context: ModelContext) {
        for snapshot in record.snapshots {
            if let item = PantryStock.item(id: snapshot.id, in: context) {
                snapshot.apply(to: item)
            } else {
                context.insert(snapshot.makeItem())
            }
        }
        // `model(for:)` would hand back a dead object for a deleted meal.
        let id = record.mealID
        var descriptor = FetchDescriptor<PlannedMeal>(predicate: #Predicate { $0.persistentModelID == id })
        descriptor.fetchLimit = 1
        if let meal = try? context.fetch(descriptor).first, !meal.isDeleted {
            meal.cookedAt = nil
        }
    }

    static func describe(_ usage: PantryStock.Usage) -> String {
        let amount = usage.amount.formatted(.number.precision(.fractionLength(0...2)))
        switch usage.unit {
        case .piece: return "\(amount) \(usage.name)"
        default: return "\(amount) \(usage.unit.label(for: usage.amount)) \(usage.name)"
        }
    }
}

// MARK: - Shopping list

struct StockEntry: Equatable {
    let id: UUID
    let key: String
    var amount: Double
    let unit: Unit
    let isStaple: Bool
    let isOut: Bool

    init(id: UUID = UUID(), key: String, amount: Double, unit: Unit, isStaple: Bool = false, isOut: Bool = false) {
        self.id = id; self.key = key; self.amount = amount; self.unit = unit
        self.isStaple = isStaple; self.isOut = isOut
    }

    init(_ item: PantryItem) {
        self.init(id: item.id, key: item.normalizedName, amount: item.amount, unit: item.unit,
                  isStaple: item.isStaple, isOut: item.isOut)
    }
}

enum ShoppingListBuilder {

    struct Need: Equatable {
        var name: String
        var amount: Double
        var unit: Unit
    }

    struct Line: Equatable {
        var name: String
        /// What's still missing; the full need when covered (for "Already at home").
        var amount: Double
        var unit: Unit
        var coveredByPantry: Bool
    }

    /// Sums ingredients across meals per ingredient and compatible unit.
    static func needs(for meals: [PlannedMeal], scale: (PlannedMeal) -> Double = PantryCooking.scale) -> [Need] {
        var result: [Need] = []
        for meal in meals {
            let factor = scale(meal)
            for ingredient in meal.recipe?.ingredients ?? [] {
                add(Need(name: ingredient.name, amount: ingredient.amount * factor, unit: ingredient.unit), to: &result)
            }
        }
        return result
    }

    static func add(_ need: Need, to needs: inout [Need]) {
        let key = IngredientNormalizer.canonicalKey(need.name)
        if let index = needs.firstIndex(where: {
            IngredientNormalizer.canonicalKey($0.name) == key
                && IngredientUnits.combine(($0.amount, $0.unit), (need.amount, need.unit), key: key) != nil
        }),
           let merged = IngredientUnits.combine((needs[index].amount, needs[index].unit), (need.amount, need.unit), key: key) {
            needs[index].amount = merged.amount
            needs[index].unit = merged.unit
        } else {
            needs.append(need)
        }
    }

    /// Subtracts stock from the total needs. Stock is consumed as it's used, so two
    /// needs can't both claim the same cream. Incompatible units don't subtract.
    static func subtract(_ needs: [Need], stock: [StockEntry]) -> [Line] {
        var remaining = stock
        return needs.map { need in
            let key = IngredientNormalizer.canonicalKey(need.name)
            if PantryExpiry.alwaysAtHome.contains(key)
                || remaining.contains(where: { $0.key == key && $0.isStaple && !$0.isOut }) {
                return Line(name: need.name, amount: need.amount, unit: need.unit, coveredByPantry: true)
            }
            var missing = need.amount
            for index in remaining.indices where remaining[index].key == key
                && !remaining[index].isStaple && !remaining[index].isOut && missing > 1e-9 {
                let entry = remaining[index]
                guard let available = IngredientUnits.convert(entry.amount, from: entry.unit, to: need.unit, key: key),
                      available > 0 else { continue }
                let taken = min(available, missing)
                missing -= taken
                let takenInEntryUnit = IngredientUnits.convert(taken, from: need.unit, to: entry.unit, key: key) ?? 0
                remaining[index].amount = max(0, entry.amount - takenInEntryUnit)
            }
            if UnitConverter.rounded(missing) <= 0 {
                return Line(name: need.name, amount: need.amount, unit: need.unit, coveredByPantry: true)
            }
            return Line(name: need.name, amount: UnitConverter.rounded(missing), unit: need.unit, coveredByPantry: false)
        }
    }

    struct Summary: Equatable {
        var toBuy: Int
        var atHome: Int
    }

    /// The home-cooked, not yet cooked recipe meals planned from `start` for `days` days.
    static func plannedMeals(from start: Date, days: Int = 7, in context: ModelContext,
                             calendar: Calendar = .current) -> [PlannedMeal] {
        let from = calendar.startOfDay(for: start)
        guard let to = calendar.date(byAdding: .day, value: days, to: from) else { return [] }
        let all = (try? context.fetch(FetchDescriptor<PlannedMeal>())) ?? []
        return all.filter { meal in
            guard let date = meal.day?.date, date >= from, date < to, meal.isShownInSlot else { return false }
            return meal.recipe != nil && meal.cookedAt == nil && (meal.cookingType ?? .homeCooked) == .homeCooked
        }
    }

    /// Replaces the unchecked plan-generated items with a fresh list for `meals`.
    /// Manual items and anything already checked off stay.
    @discardableResult
    static func rebuild(for meals: [PlannedMeal], in context: ModelContext) -> Summary {
        let existing = (try? context.fetch(FetchDescriptor<ShoppingItem>())) ?? []
        for item in existing where item.fromPlan && !item.isChecked {
            context.delete(item)
        }
        let lines = subtract(needs(for: meals), stock: PantryStock.items(in: context).map(StockEntry.init))
        for line in lines {
            let item = ShoppingItem(name: line.name, amount: line.amount, unit: line.unit)
            item.fromPlan = true
            item.coveredByPantry = line.coveredByPantry
            context.insert(item)
        }
        return Summary(toBuy: lines.filter { !$0.coveredByPantry }.count,
                       atHome: lines.filter(\.coveredByPantry).count)
    }

    /// Plan rows list what the meals need; the pantry gets the whole packs that come home,
    /// so the rest after cooking stays visible.
    static func boughtQuantity(_ item: ShoppingItem) -> (amount: Double, unit: Unit) {
        item.fromPlan ? PackSizes.purchase(name: item.name, amount: item.amount, unit: item.unit) : (item.amount, item.unit)
    }

    /// Checked-off items go into the pantry once; unchecking takes them out again.
    static func syncCheckedItems(_ items: [ShoppingItem], in context: ModelContext, now: Date = Date()) {
        for item in items {
            if item.isChecked, item.pantryAddedAt == nil, !item.coveredByPantry {
                let bought = boughtQuantity(item)
                PantryStock.add(PantryAddition(name: item.name, amount: bought.amount, unit: bought.unit, source: .shopping),
                                in: context, now: now)
                item.pantryAddedAt = now
            } else if !item.isChecked, item.pantryAddedAt != nil {
                var ignored: [PantryItemSnapshot] = []
                let bought = boughtQuantity(item)
                PantryStock.take(name: item.name, amount: bought.amount, unit: bought.unit, in: context, snapshots: &ignored)
                item.pantryAddedAt = nil
            }
        }
    }
}
