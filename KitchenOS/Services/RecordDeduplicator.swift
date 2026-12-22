//
//  RecordDeduplicator.swift
//  KitchenOS
//
//  CloudKit sync can produce two `Day` rows for the same date (each device created
//  one offline) or two `UserPreferences` rows. Merging only moves and copies: a Day
//  is never deleted (its cascade would take meals still syncing onto it), and a twin
//  meal is deleted only when the survivor is fixed by the days' timestamps alone,
//  since meal counts differ between devices while CloudKit is still importing.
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

    /// Which of two meals in one slot is shown. Identical twins: the one holding the votes, or they'd vanish from view.
    static func mealPrecedes(_ a: PlannedMeal, _ b: PlannedMeal) -> Bool {
        let sa = mealSignature(a), sb = mealSignature(b)
        if sa != sb { return sa < sb }
        return (a.votes ?? []).count > (b.votes ?? []).count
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
            for loser in sorted.dropFirst() where !(loser.plannedMeals ?? []).isEmpty {
                // Equal timestamps: the survivor can differ per device, so only move.
                let survivorIsFixed = survivor.date < loser.date
                for meal in loser.plannedMeals ?? [] {
                    if let kept = survivor.plannedMeals?.first(where: {
                        $0 !== meal && mealContent($0) == mealContent(meal)
                    }) {
                        carryOver(from: meal, to: kept)
                        if survivorIsFixed {
                            for vote in meal.votes ?? [] { vote.meal = kept }
                            meal.votes = []
                            context.delete(meal)
                            changed = true
                            continue
                        }
                        carryOver(from: kept, to: meal)
                        // Only one twin is shown; its votes must live on that one (VoteResolver keeps the latest per member).
                        let visible = mealPrecedes(meal, kept) ? meal : kept
                        let hidden = visible === meal ? kept : meal
                        for vote in hidden.votes ?? [] { vote.meal = visible }
                        hidden.votes = []
                    }
                    // Different meals in the same slot stay; `Day.meal(for:)` shows the same one everywhere.
                    meal.day = survivor
                    changed = true
                }
                loser.plannedMeals = []
            }
        }
        return changed
    }

    /// Fills what only `source` has, so whichever twin a device keeps loses nothing.
    private static func carryOver(from source: PlannedMeal, to target: PlannedMeal) {
        if target.ratingGiven == nil { target.ratingGiven = source.ratingGiven }
        if target.cookedAt == nil { target.cookedAt = source.cookedAt }
        if !target.makesExtra { target.makesExtra = source.makesExtra }
        if target.notes.isEmpty { target.notes = source.notes }
    }

    private static func mealContent(_ meal: PlannedMeal) -> String {
        [meal.type.rawValue, meal.recipe?.id.uuidString ?? "", meal.title ?? "", meal.cookingType?.rawValue ?? ""]
            .joined(separator: "\u{1F}")
    }

    /// Copies every allergy and dislike onto every copy; never deletes, so two devices
    /// picking different survivors can't each remove the other's copy.
    static func mergePreferences(_ all: [UserPreferences], in context: ModelContext) -> Bool {
        guard all.count > 1 else { return false }
        let allergies = all.reduce([String]()) { union($0, $1.allergies) }
        let dislikes = all.reduce([String]()) { union($0, $1.dislikedIngredients) }
        var changed = false
        for prefs in all {
            let a = union(prefs.allergies, allergies), d = union(prefs.dislikedIngredients, dislikes)
            if a != prefs.allergies { prefs.allergies = a; changed = true }
            if d != prefs.dislikedIngredients { prefs.dislikedIngredients = d; changed = true }
        }
        return changed
    }

    private static func union(_ a: [String], _ b: [String]) -> [String] {
        a + b.filter { !a.contains($0) }
    }
}
