//
//  HouseholdStore.swift
//  KitchenOS
//
//  SwiftData side of the household vote: members, writing votes, and building
//  `HouseholdTaste` / `FairnessHint` from the stored plan.
//

import Foundation
import SwiftData

enum HouseholdStore {

    /// One row per member id (twins of "Me" from other devices collapse), in list order.
    static func roster(_ all: [HouseholdMember]) -> [HouseholdMember] {
        let groups = Dictionary(grouping: all, by: \.id)
        let canonical = groups.values.compactMap { twins in
            twins.min { ($0.createdAt, $0.name) < ($1.createdAt, $1.name) }
        }
        return canonical.sorted {
            if $0.isMe != $1.isMe { return $0.isMe }
            return ($0.sortOrder, $0.createdAt) < ($1.sortOrder, $1.createdAt)
        }
    }

    /// The device owner is always a member. Same id everywhere, so devices converge.
    @discardableResult
    static func ensureMe(in context: ModelContext) -> Bool {
        let meID = HouseholdMember.meID
        let existing = (try? context.fetchCount(FetchDescriptor<HouseholdMember>(predicate: #Predicate { $0.id == meID }))) ?? 0
        guard existing == 0 else { return false }
        context.insert(HouseholdMember(id: meID, name: "Me", isMe: true))
        return true
    }

    /// Removes a member and their twins; their votes stay (they no longer count).
    static func delete(_ member: HouseholdMember, in context: ModelContext) {
        guard !member.isMe else { return }
        let id = member.id
        let twins = (try? context.fetch(FetchDescriptor<HouseholdMember>(predicate: #Predicate { $0.id == id }))) ?? [member]
        twins.forEach(context.delete)
    }

    static func resolvedVotes(_ meal: PlannedMeal) -> [UUID: Int] {
        VoteResolver.resolve((meal.votes ?? []).compactMap { vote in
            vote.memberID.map { VoteRecord(memberID: $0, value: vote.value, createdAt: vote.createdAt) }
        })
    }

    /// Sets (+1/-1) or clears (0) a member's vote. Every row of that member is rewritten,
    /// so the meal never shows two verdicts for one person.
    static func setVote(_ value: Int, member: UUID, on meal: PlannedMeal, in context: ModelContext, now: Date = Date()) {
        let rows = (meal.votes ?? []).filter { $0.memberID == member }
        if rows.isEmpty {
            guard value != 0 else { return }
            let vote = MealVote(memberID: member, value: value, recipeID: meal.recipe?.id, meal: meal, createdAt: now)
            context.insert(vote)
            if meal.votes == nil { meal.votes = [] }
            meal.votes?.append(vote)
        } else {
            for row in rows {
                row.value = value
                row.createdAt = now
                if row.recipeID == nil { row.recipeID = meal.recipe?.id }
            }
        }
    }

    // MARK: Learning input

    static func tasteRecipe(_ recipe: Recipe) -> TasteRecipe {
        TasteRecipe(
            key: TasteRecipe.key(id: recipe.id, title: recipe.title),
            tags: (recipe.tags ?? []).map(\.name),
            ingredients: (recipe.ingredients ?? []).map { IngredientNormalizer.canonicalKey($0.name) }
        )
    }

    /// The meal as it was when voted: its recipe if still linked, else the stored id and the snapshot tags.
    static func tasteRecipe(for meal: PlannedMeal, recipeID: UUID?) -> TasteRecipe {
        if let recipe = meal.recipe { return tasteRecipe(recipe) }
        return TasteRecipe(key: TasteRecipe.key(id: recipeID, title: meal.historicalRecipeName ?? meal.displayTitle),
                           tags: meal.historicalTags ?? [], ingredients: [])
    }

    static func events(from meals: [PlannedMeal]) -> [TasteEvent] {
        meals.flatMap { meal -> [TasteEvent] in
            // Twins in one slot: only the one the UI shows counts.
            if let day = meal.day, let shown = day.meal(for: meal.type), shown !== meal { return [] }
            guard let votes = meal.votes, !votes.isEmpty else { return [] }
            let date = meal.day?.date ?? votes.map(\.createdAt).max() ?? Date()
            let recipe = tasteRecipe(for: meal, recipeID: votes.compactMap(\.recipeID).first)
            return resolvedVotes(meal).map { TasteEvent(memberID: $0.key, value: $0.value, date: date, recipe: recipe) }
        }
    }

    static func taste(members: [HouseholdMember], meals: [PlannedMeal], now: Date = Date()) -> HouseholdTaste {
        let roster = roster(members).map { HouseholdTaste.Member(id: $0.id, name: $0.name) }
        return HouseholdTaste(members: roster, events: events(from: meals), now: now)
    }

    /// Fairness hint over allowed recipes not planned from today on.
    static func fairnessHint(taste: HouseholdTaste, meals: [PlannedMeal], recipes: [Recipe],
                             preferences: UserPreferences?, now: Date = Date(), calendar: Calendar = .current) -> FairnessHint? {
        guard taste.fairnessMemberID != nil else { return nil }
        let today = calendar.startOfDay(for: now)
        let planned = Set(meals.filter { ($0.day?.date ?? .distantPast) >= today }.compactMap { $0.recipe?.id })
        var likes: [UUID: [UUID: Int]] = [:]
        for meal in meals {
            guard let id = meal.recipe?.id else { continue }
            for (member, value) in resolvedVotes(meal) where value > 0 { likes[id, default: [:]][member, default: 0] += 1 }
        }
        let candidates = recipes
            .filter { !planned.contains($0.id) && likes[$0.id] != nil }
            .filter { recipe in preferences.map { DietaryFilter.isAllowed(recipe, preferences: $0) } ?? true }
            .map { FairnessHint.Candidate(id: $0.id, title: $0.title, likesByMember: likes[$0.id] ?? [:]) }
        return FairnessHint.make(household: taste, candidates: candidates)
    }

    /// First free dinner (then lunch) from today on, within a week. Today's slots only before their time.
    static func freeSlot(days: [Day], now: Date = Date(), calendar: Calendar = .current) -> LeftoverSuggester.Slot? {
        let today = calendar.startOfDay(for: now)
        for offset in 0..<7 {
            guard let date = calendar.date(byAdding: .day, value: offset, to: today) else { continue }
            let day = RecordDeduplicator.canonicalDay(in: days, for: date)
            for type in [MealType.dinner, .lunch] where day?.meal(for: type) == nil {
                if offset == 0 && MealTiming.hasHappened(type, on: date, now: now, calendar: calendar) { continue }
                return .init(date: date, type: type)
            }
        }
        return nil
    }
}
