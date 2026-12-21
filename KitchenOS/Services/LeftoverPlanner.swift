//
//  LeftoverPlanner.swift
//  KitchenOS
//
//  "Nothing left over": walks the planned meals day by day per perishable
//  ingredient, uses pantry stock first, buys whole packs for the rest and reports
//  what remains of each opened pack and until when it keeps. Pure value types;
//  `LeftoverReport` feeds it from SwiftData.
//

import Foundation

enum LeftoverPlanner {

    struct Use: Equatable {
        var name: String
        var amount: Double
        var unit: Unit
    }

    struct Meal {
        var date: Date
        var type: MealType
        /// Already scaled (servings, people, make-extra).
        var uses: [Use]
    }

    struct Stock {
        var key: String
        var name: String = ""
        var amount: Double
        var unit: Unit
        var useBy: Date?
        var isStaple: Bool = false
        var isOut: Bool = false
    }

    struct Leftover: Identifiable, Equatable {
        var key: String
        var name: String
        /// In the pack's unit.
        var amount: Double
        var unit: Unit
        /// Day of the last planned meal that used this pack.
        var lastUsed: Date
        var keepsUntil: Date
        var fromPurchase: Bool
        /// An opened rest already in the pantry that no planned meal uses.
        var inPantry: Bool = false

        var id: String { key + "\(lastUsed.timeIntervalSinceReferenceDate)" }
    }

    struct Ingredient: Equatable {
        var key: String
        var name: String
        var needed: Double
        var unit: Unit
        /// Whole packs, in the pack's unit.
        var bought: Double
        var packsBought: Int
        /// Pantry stock + bought − needed (spoiled rests included).
        var remainder: Double
    }

    struct Result: Equatable {
        var leftovers: [Leftover]
        var ingredients: [Ingredient]
        /// Share of the bought perishable quantity (in packs) the plan uses, 0–100; nil when nothing is bought.
        var score: Int?
    }

    /// Below this share of a pack a rest is rounding dust, not a leftover.
    static let dust = 0.02

    static func plan(meals: [Meal], stock: [Stock], now: Date, calendar: Calendar = .current,
                     pack: (String) -> PackSize? = { PackSizes.pack(forKey: $0) }) -> Result {
        let today = calendar.startOfDay(for: now)
        let ordered = meals.sorted {
            (calendar.startOfDay(for: $0.date), $0.type.dayOrder) < (calendar.startOfDay(for: $1.date), $1.type.dayOrder)
        }

        // key → chronological uses
        var usesByKey: [String: [(day: Date, use: Use)]] = [:]
        var keyOrder: [String] = []
        for meal in ordered {
            let day = calendar.startOfDay(for: meal.date)
            for use in meal.uses where use.amount > 0 {
                let key = IngredientNormalizer.canonicalKey(use.name)
                if usesByKey[key] == nil { keyOrder.append(key) }
                usesByKey[key, default: []].append((day, use))
            }
        }

        var leftovers: [Leftover] = []
        var ingredients: [Ingredient] = []
        var boughtPacks = 0.0
        var usedPacks = 0.0

        for key in keyOrder {
            guard let size = pack(key), size.amount > 0, !PantryExpiry.alwaysAtHome.contains(key),
                  !stock.contains(where: { $0.key == key && $0.isStaple && !$0.isOut }),
                  let uses = usesByKey[key] else { continue }
            let density = IngredientCatalog.density(forKey: key)
            let name = uses[0].use.name

            var batches: [Batch] = stock
                .filter { $0.key == key && !$0.isOut && $0.amount > 0 }
                .compactMap { entry in
                    size.quantity(entry.amount, entry.unit, catalogDensity: density).map {
                        Batch(amount: $0, keepsUntil: entry.useBy.map { calendar.startOfDay(for: $0) }, fromPurchase: false)
                    }
                }
            let stockTotal = batches.reduce(0) { $0 + $1.amount }
            var needed = 0.0, bought = 0.0, packs = 0, used = 0.0
            var spoiled: [Batch] = []

            for (day, use) in uses {
                guard let quantity = size.quantity(use.amount, use.unit, catalogDensity: density) else { continue }
                needed += quantity
                // Opened rests past their date are thrown away before this meal.
                for index in batches.indices.reversed() where (batches[index].keepsUntil.map { $0 < day } ?? false) {
                    let gone = batches.remove(at: index)
                    if gone.opened != nil || gone.fromPurchase { spoiled.append(gone) }
                }
                batches.sort { ($0.keepsUntil ?? .distantFuture) < ($1.keepsUntil ?? .distantFuture) }

                var missing = quantity
                for index in batches.indices where missing > 1e-9 && batches[index].amount > 1e-9 {
                    let taken = min(batches[index].amount, missing)
                    batches[index].take(taken, on: day, openedKeepDays: size.openedKeepDays, calendar: calendar)
                    if batches[index].fromPurchase { used += taken }
                    missing -= taken
                }
                if missing > size.amount * dust {
                    let count = Int((missing / size.amount - 1e-6).rounded(.up))
                    let shelf = size.unopenedKeepDays
                        ?? PantryExpiry.defaultKeepDays(category: size.category, area: PantryExpiry.defaultArea(for: size.category))
                    // Short-lived food is bought closer to the day it's cooked.
                    let fromToday = calendar.date(byAdding: .day, value: shelf, to: today) ?? today
                    let unopenedUntil = fromToday >= day ? fromToday : (calendar.date(byAdding: .day, value: shelf, to: day) ?? day)
                    var batch = Batch(amount: Double(count) * size.amount, keepsUntil: unopenedUntil, fromPurchase: true)
                    batch.take(missing, on: day, openedKeepDays: size.openedKeepDays, calendar: calendar)
                    batches.append(batch)
                    bought += Double(count) * size.amount
                    packs += count
                    used += missing
                }
            }

            for batch in spoiled + batches where (batch.opened != nil || batch.fromPurchase) && batch.amount > size.amount * dust {
                guard let lastUsed = batch.lastUsed, let keepsUntil = batch.keepsUntil else { continue }
                leftovers.append(Leftover(key: key, name: name, amount: UnitConverter.rounded(batch.amount), unit: size.unit,
                                          lastUsed: lastUsed, keepsUntil: keepsUntil, fromPurchase: batch.fromPurchase))
            }
            ingredients.append(Ingredient(key: key, name: name, needed: UnitConverter.rounded(needed), unit: size.unit,
                                          bought: bought, packsBought: packs,
                                          remainder: UnitConverter.rounded(max(0, stockTotal + bought - needed))))
            boughtPacks += bought / size.amount
            usedPacks += min(used, bought) / size.amount
        }

        // Opened rests in the pantry (not a whole number of packs) that no planned meal touches.
        let yesterday = calendar.date(byAdding: .day, value: -1, to: today) ?? today
        for entry in stock where usesByKey[entry.key] == nil && !entry.isStaple && !entry.isOut && entry.amount > 0 {
            guard let useBy = entry.useBy, calendar.startOfDay(for: useBy) >= today,
                  let size = pack(entry.key), size.amount > 0,
                  let quantity = size.quantity(entry.amount, entry.unit, catalogDensity: IngredientCatalog.density(forKey: entry.key))
            else { continue }
            let packs = quantity / size.amount
            guard abs(packs - packs.rounded()) > dust else { continue }
            leftovers.append(Leftover(key: entry.key, name: entry.name, amount: UnitConverter.rounded(quantity), unit: size.unit,
                                      lastUsed: yesterday, keepsUntil: calendar.startOfDay(for: useBy),
                                      fromPurchase: false, inPantry: true))
        }

        let score = boughtPacks > 0 ? Int((usedPacks / boughtPacks * 100).rounded()) : nil
        leftovers.sort { ($0.keepsUntil, $0.key) < ($1.keepsUntil, $1.key) }
        return Result(leftovers: leftovers, ingredients: ingredients, score: score)
    }

    private struct Batch {
        var amount: Double
        var keepsUntil: Date?
        var fromPurchase: Bool
        var opened: Date? = nil
        var lastUsed: Date? = nil

        mutating func take(_ quantity: Double, on day: Date, openedKeepDays: Int, calendar: Calendar) {
            amount -= quantity
            lastUsed = day
            if opened == nil {
                opened = day
                let openedUntil = calendar.date(byAdding: .day, value: openedKeepDays, to: day) ?? day
                keepsUntil = min(keepsUntil ?? openedUntil, openedUntil)
            }
        }
    }
}

extension MealType {
    /// Order within a day.
    var dayOrder: Int {
        switch self {
        case .breakfast: return 0
        case .lunch: return 1
        case .snack: return 2
        case .dinner: return 3
        }
    }
}
