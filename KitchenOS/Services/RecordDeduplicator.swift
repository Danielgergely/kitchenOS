//
//  RecordDeduplicator.swift
//  KitchenOS
//
//  CloudKit sync can produce two `Day` rows for the same date (each device created
//  one offline) or two `UserPreferences` rows. Every device must pick the same
//  survivor, or each deletes the other's copy, so the order below uses only synced
//  content — never persistentModelID, which differs per device. Exact ties are left
//  alone; lookups then read the same canonical record everywhere.
//
import Foundation
import SwiftData

enum RecordDeduplicator {

    // MARK: - Ordering

    /// Strict ordering on synced fields; `false` both ways means indistinguishable.
    static func dayPrecedes(_ a: Day, _ b: Day) -> Bool {
        if a.date != b.date { return a.date < b.date }
        // More meals first, so adding a meal to the canonical copy never hands that role to an empty twin.
        let ma = a.plannedMeals?.count ?? 0, mb = b.plannedMeals?.count ?? 0
        if ma != mb { return ma > mb }
        if (a.note ?? "") != (b.note ?? "") { return (a.note ?? "") < (b.note ?? "") }
        return mealSignature(a) < mealSignature(b)
    }

    private static func mealSignature(_ day: Day) -> String {
        (day.plannedMeals ?? []).map(mealSignature).sorted().joined(separator: "\u{1E}")
    }

    static func mealSignature(_ meal: PlannedMeal) -> String {
        [
            meal.type.rawValue,
            meal.recipe?.id.uuidString ?? "",
            meal.title ?? "",
            meal.cookingType?.rawValue ?? "",
            meal.notes,
            meal.ratingGiven.map(String.init) ?? "",
            meal.guestCount.map(String.init) ?? "",
        ].joined(separator: "\u{1F}")
    }

    static func prefsPrecedes(_ a: UserPreferences, _ b: UserPreferences) -> Bool {
        let ca = filledFieldCount(a), cb = filledFieldCount(b)
        if ca != cb { return ca > cb }
        return prefsSignature(a) < prefsSignature(b)
    }

    private static func filledFieldCount(_ p: UserPreferences) -> Int {
        [
            p.cookingSkillLevel != .intermediate,
            p.dietaryPreferences != .none,
            !p.allergies.isEmpty,
            !p.dislikedIngredients.isEmpty,
            p.targetDailyCalories != nil,
            p.eatOutFrequency != nil,
            p.takeOutFrequency != nil,
            p.maxPrepTimeMinutes != nil,
            p.planLeftovers,
            !p.favoriteTags.isEmpty,
            !p.favoriteIngredients.isEmpty,
            !p.foodTypeFrequencies.isEmpty,
        ].filter { $0 }.count
    }

    private static func prefsSignature(_ p: UserPreferences) -> String {
        let freq = p.foodTypeFrequencies.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }
        return [
            p.id,
            p.cookingSkillLevel.rawValue,
            p.dietaryPreferences.rawValue,
            p.allergies.joined(separator: ","),
            p.dislikedIngredients.joined(separator: ","),
            p.targetDailyCalories.map(String.init) ?? "",
            p.eatOutFrequency.map(String.init) ?? "",
            p.takeOutFrequency.map(String.init) ?? "",
            p.maxPrepTimeMinutes.map(String.init) ?? "",
            String(p.planLeftovers),
            p.favoriteTags.joined(separator: ","),
            p.favoriteIngredients.joined(separator: ","),
            freq.joined(separator: ","),
        ].joined(separator: "\u{1F}")
    }

    // MARK: - Lookups

    /// The plan for a calendar day; with duplicates, the one every device writes to.
    static func canonicalDay(in days: [Day], for date: Date) -> Day? {
        days.filter { Calendar.current.isDate($0.date, inSameDayAs: date) }.min(by: dayPrecedes)
    }

    static func canonicalPreferences(_ all: [UserPreferences]) -> UserPreferences? {
        all.min(by: prefsPrecedes)
    }

    // MARK: - Merge

    /// Merges duplicates and saves. Returns true when something changed.
    @discardableResult
    static func run(in context: ModelContext) -> Bool {
        let days = (try? context.fetch(FetchDescriptor<Day>())) ?? []
        let prefs = (try? context.fetch(FetchDescriptor<UserPreferences>())) ?? []
        let mergedDays = mergeDays(days, in: context)
        let mergedPrefs = mergePreferences(prefs, in: context)
        let changed = mergedDays || mergedPrefs
        guard changed else { return false }
        do {
            try context.save()
        } catch {
            print("❌ Merging duplicate records failed: \(error)")
            context.rollback()
            return false
        }
        return true
    }

    static func mergeDays(_ days: [Day], in context: ModelContext) -> Bool {
        let groups = Dictionary(grouping: days) { Calendar.current.startOfDay(for: $0.date) }
        var changed = false
        for group in groups.values where group.count > 1 {
            let sorted = group.sorted(by: dayPrecedes)
            let survivor = sorted[0]
            for loser in sorted.dropFirst() where dayPrecedes(survivor, loser) {
                for meal in loser.plannedMeals ?? [] {
                    if let kept = survivor.meal(for: meal.type),
                       mealContent(kept) == mealContent(meal) {
                        // Same meal planned on both copies: keep one, carry over what only the other has.
                        if kept.ratingGiven == nil { kept.ratingGiven = meal.ratingGiven }
                        if kept.cookedAt == nil { kept.cookedAt = meal.cookedAt }
                        if !kept.makesExtra { kept.makesExtra = meal.makesExtra }
                        if kept.notes.isEmpty { kept.notes = meal.notes }
                        context.delete(meal)
                    } else {
                        // Different meals in the same slot stay; `Day.meal(for:)` shows the first.
                        meal.day = survivor
                    }
                }
                loser.plannedMeals = []
                context.delete(loser)
                changed = true
            }
        }
        return changed
    }

    private static func mealContent(_ meal: PlannedMeal) -> String {
        [meal.type.rawValue, meal.recipe?.id.uuidString ?? "", meal.title ?? "", meal.cookingType?.rawValue ?? ""]
            .joined(separator: "\u{1F}")
    }

    static func mergePreferences(_ all: [UserPreferences], in context: ModelContext) -> Bool {
        guard all.count > 1 else { return false }
        let sorted = all.sorted(by: prefsPrecedes)
        let survivor = sorted[0]
        var changed = false
        for loser in sorted.dropFirst() where prefsPrecedes(survivor, loser) {
            // Never drop an allergy or dislike that was only recorded on the other copy.
            survivor.allergies = union(survivor.allergies, loser.allergies)
            survivor.dislikedIngredients = union(survivor.dislikedIngredients, loser.dislikedIngredients)
            context.delete(loser)
            changed = true
        }
        return changed
    }

    private static func union(_ a: [String], _ b: [String]) -> [String] {
        a + b.filter { !a.contains($0) }
    }
}
