//
//  LeftoverSuggestions.swift
//  KitchenOS
//
//  Library recipes that use up predicted leftovers in a free lunch/dinner slot
//  before they spoil, and `LeftoverReport`, which feeds the planner and the
//  suggester from SwiftData for the week plan and the dashboard.
//

import Foundation
import SwiftData

enum LeftoverSuggester {

    struct Candidate {
        var id: UUID
        var title: String
        var uses: [LeftoverPlanner.Use]
        /// `RuleBasedRecommender.preference`.
        var preference: Double
    }

    struct Slot: Hashable {
        var date: Date
        var type: MealType
    }

    struct Suggestion: Identifiable, Equatable {
        var recipeID: UUID
        var title: String
        var slot: Slot
        /// Keys of the leftovers it uses up.
        var uses: [String]
        var score: Double

        var id: UUID { recipeID }
    }

    /// A recipe must use at least this share of a leftover to count for it.
    static let minimumShare = 0.25

    static func suggest(for leftovers: [LeftoverPlanner.Leftover], candidates: [Candidate], freeSlots: [Slot],
                        calendar: Calendar = .current,
                        pack: (String) -> PackSize? = { PackSizes.pack(forKey: $0) }) -> [Suggestion] {
        guard !leftovers.isEmpty, !freeSlots.isEmpty else { return [] }
        let slots = freeSlots
            .filter { $0.type == .lunch || $0.type == .dinner }
            .sorted { (calendar.startOfDay(for: $0.date), $0.type == .dinner ? 0 : 1)
                < (calendar.startOfDay(for: $1.date), $1.type == .dinner ? 0 : 1) }

        var result: [Suggestion] = []
        for candidate in candidates {
            let keyed = candidate.uses.map { (key: IngredientNormalizer.canonicalKey($0.name), use: $0) }
            // leftover index → (share used, would open another pack)
            var matches: [(index: Int, share: Double, overflow: Bool)] = []
            for (index, leftover) in leftovers.enumerated() {
                guard let size = pack(leftover.key) else { continue }
                let density = IngredientCatalog.density(forKey: leftover.key)
                let quantity = keyed
                    .filter { $0.key == leftover.key }
                    .compactMap { size.quantity($0.use.amount, $0.use.unit, catalogDensity: density) }
                    .reduce(0, +)
                guard quantity > 0, leftover.amount > 0 else { continue }
                let share = min(quantity, leftover.amount) / leftover.amount
                guard share >= minimumShare else { continue }
                matches.append((index, share, quantity > leftover.amount + size.amount * LeftoverPlanner.dust))
            }
            guard let primary = matches.max(by: { $0.share < $1.share }) else { continue }
            let anchor = leftovers[primary.index]
            guard let slot = slots.first(where: { slot in
                let day = calendar.startOfDay(for: slot.date)
                return day > anchor.lastUsed && day <= anchor.keepsUntil
            }) else { continue }

            let day = calendar.startOfDay(for: slot.date)
            let valid = matches.filter {
                let leftover = leftovers[$0.index]
                return day > leftover.lastUsed && day <= leftover.keepsUntil
            }
            // Opening a new pack just moves the leftover, so it counts for less.
            let usedUp = valid.reduce(0.0) { $0 + ($1.overflow ? $1.share * 0.5 : $1.share) }
            result.append(Suggestion(recipeID: candidate.id, title: candidate.title, slot: slot,
                                     uses: valid.map { leftovers[$0.index].key },
                                     score: usedUp * 10 + candidate.preference))
        }
        return result.sorted { ($0.score, $1.title) > ($1.score, $0.title) }
    }
}

// MARK: - From SwiftData

struct LeftoverReport {
    var result: LeftoverPlanner.Result
    var suggestions: [LeftoverSuggester.Suggestion]

    var leftovers: [LeftoverPlanner.Leftover] { result.leftovers }

    /// Best suggestions that use this leftover.
    func suggestions(for leftover: LeftoverPlanner.Leftover, limit: Int = 2) -> [LeftoverSuggester.Suggestion] {
        Array(suggestions.filter { $0.uses.contains(leftover.key) }.prefix(limit))
    }

    /// `meals` are all planned meals; only home-cooked, uncooked recipe meals in the window count.
    static func build(start: Date, days: Int = 7, meals: [PlannedMeal], pantry: [PantryItem], recipes: [Recipe],
                      preferences: UserPreferences?, household: HouseholdTaste = .empty,
                      now: Date = Date(), calendar: Calendar = .current) -> LeftoverReport {
        let from = calendar.startOfDay(for: start)
        let to = calendar.date(byAdding: .day, value: days, to: from) ?? from
        let inWindow = meals.filter { meal in
            guard let date = meal.day?.date, meal.isShownInSlot else { return false }
            return date >= from && date < to
        }
        let planned = inWindow.filter {
            $0.recipe != nil && $0.cookedAt == nil && ($0.cookingType ?? .homeCooked) == .homeCooked
        }
        let plannerMeals = planned.compactMap { meal -> LeftoverPlanner.Meal? in
            guard let date = meal.day?.date, let recipe = meal.recipe else { return nil }
            let factor = PantryCooking.scale(for: meal)
            return LeftoverPlanner.Meal(date: date, type: meal.type, uses: (recipe.ingredients ?? []).map {
                LeftoverPlanner.Use(name: $0.name, amount: $0.amount * factor, unit: $0.unit)
            })
        }
        let stock = pantry.map {
            LeftoverPlanner.Stock(key: $0.normalizedName, name: $0.name, amount: $0.amount, unit: $0.unit, useBy: $0.useBy,
                                  isStaple: $0.isStaple, isOut: $0.isOut)
        }
        let result = LeftoverPlanner.plan(meals: plannerMeals, stock: stock, now: now, calendar: calendar)
        guard !result.leftovers.isEmpty else { return LeftoverReport(result: result, suggestions: []) }

        let today = calendar.startOfDay(for: now)
        var freeSlots: [LeftoverSuggester.Slot] = []
        for offset in 0..<days {
            guard let date = calendar.date(byAdding: .day, value: offset, to: from), date >= today else { continue }
            for type in [MealType.lunch, .dinner] where !inWindow.contains(where: {
                $0.type == type && calendar.isDate($0.day?.date ?? .distantPast, inSameDayAs: date)
            }) {
                freeSlots.append(.init(date: date, type: type))
            }
        }

        let plannedIDs = Set(inWindow.compactMap { $0.recipe?.id })
        let weekAgo = calendar.date(byAdding: .day, value: -7, to: today) ?? today
        let recent = Set(meals.filter { ($0.day?.date ?? .distantPast) >= weekAgo && ($0.day?.date ?? .distantFuture) < today }
            .map { $0.displayTitle.lowercased() })
        let candidates = recipes
            .filter { !plannedIDs.contains($0.id) }
            .filter { recipe in preferences.map { DietaryFilter.isAllowed(recipe, preferences: $0) } ?? true }
            .map { recipe in
                LeftoverSuggester.Candidate(
                    id: recipe.id, title: recipe.title,
                    uses: (recipe.ingredients ?? []).map { .init(name: $0.name, amount: $0.amount, unit: $0.unit) },
                    preference: RuleBasedRecommender.preference(recipe, preferences: preferences, recentTitles: recent,
                                                                household: household).score)
            }
        let suggestions = LeftoverSuggester.suggest(for: result.leftovers, candidates: candidates,
                                                    freeSlots: freeSlots, calendar: calendar)
        return LeftoverReport(result: result, suggestions: suggestions)
    }
}

// MARK: - Copy

enum LeftoverText {

    /// "100 ml", "½ bunch", "2 pieces"
    static func amount(_ leftover: LeftoverPlanner.Leftover) -> String {
        switch leftover.unit.dimension {
        case .mass, .volume:
            let shown = UnitConverter.display(base: UnitConverter.toBase(leftover.amount, leftover.unit), like: leftover.unit)
            return shown.unit.quantity(shown.amount, fractionDigits: 0...1)
        case .count:
            let number = leftover.amount.formatted(.number.precision(.fractionLength(0...1)))
            return leftover.amount == 1 ? "1 piece" : "\(number) pieces"
        }
    }

    /// "100 ml cream left after Tue · keeps until Fri"
    static func line(_ leftover: LeftoverPlanner.Leftover) -> String {
        if leftover.inPantry {
            return "\(amount(leftover)) \(leftover.name.lowercased()) in the pantry · keeps until \(weekday(leftover.keepsUntil))"
        }
        return "\(amount(leftover)) \(leftover.name.lowercased()) left after \(weekday(leftover.lastUsed)) · keeps until \(weekday(leftover.keepsUntil))"
    }

    /// "Wed dinner"
    static func slot(_ slot: LeftoverSuggester.Slot) -> String {
        "\(weekday(slot.date)) \(slot.type.rawValue.lowercased())"
    }

    static func weekday(_ date: Date) -> String {
        date.formatted(.dateTime.weekday(.abbreviated))
    }
}
