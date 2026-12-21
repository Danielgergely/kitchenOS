//
//  HouseholdTaste.swift
//  KitchenOS
//
//  Pure logic behind the household vote: which vote counts, what each person likes
//  (recipes, tags, ingredients, fading with age), how a recipe scores for everyone with
//  a boost for whoever has gone longest without a favourite, and the fairness hint.
//

import Foundation
import SwiftData

// MARK: - Votes

nonisolated struct VoteRecord: Equatable, Sendable {
    var memberID: UUID
    var value: Int
    var createdAt: Date
}

nonisolated enum VoteResolver {
    /// One vote per member: the latest wins; on a tie the higher value, so every device agrees.
    /// Cleared (0) votes are left out.
    static func resolve(_ votes: [VoteRecord]) -> [UUID: Int] {
        var latest: [UUID: VoteRecord] = [:]
        for vote in votes {
            if let current = latest[vote.memberID],
               (current.createdAt, current.value) >= (vote.createdAt, vote.value) { continue }
            latest[vote.memberID] = vote
        }
        return latest.compactMapValues { $0.value == 0 ? nil : ($0.value > 0 ? 1 : -1) }
    }
}

// MARK: - Taste profile

/// A recipe as the taste math sees it.
nonisolated struct TasteRecipe: Sendable {
    var key: String
    var tags: [String]
    /// `IngredientNormalizer.canonicalKey`s.
    var ingredients: [String]

    static func key(id: UUID?, title: String) -> String {
        id?.uuidString ?? "title:" + title.lowercased()
    }
}

/// One resolved 👍/👎 by one person on one meal.
nonisolated struct TasteEvent: Sendable {
    var memberID: UUID
    var value: Int
    var date: Date
    var recipe: TasteRecipe
}

nonisolated struct TasteProfile: Equatable, Sendable {
    var recipes: [String: Double] = [:]
    var tags: [String: Double] = [:]
    var ingredients: [String: Double] = [:]
    var lastFavourite: Date?
    var voteCount = 0

    /// A vote this many days old counts half.
    static let halfLifeDays = 60.0

    static func weight(age: TimeInterval) -> Double {
        pow(0.5, max(0, age) / 86_400 / halfLifeDays)
    }

    static func build(_ events: [TasteEvent], now: Date) -> TasteProfile {
        var profile = TasteProfile()
        for event in events {
            let w = Double(event.value) * weight(age: now.timeIntervalSince(event.date))
            profile.recipes[event.recipe.key, default: 0] += w
            for tag in Set(event.recipe.tags.map { $0.lowercased() }) { profile.tags[tag, default: 0] += w }
            for key in Set(event.recipe.ingredients) { profile.ingredients[key, default: 0] += w }
            profile.voteCount += 1
            if event.value > 0, event.date > (profile.lastFavourite ?? .distantPast) { profile.lastFavourite = event.date }
        }
        return profile
    }

    /// Predicted liking in -1...1: the recipe itself counts most, then its tags, then ingredients.
    func predict(_ recipe: TasteRecipe) -> Double {
        let direct = recipes[recipe.key].map(tanh) ?? 0
        let tag = Self.mean(recipe.tags.compactMap { tags[$0.lowercased()] }.map(tanh))
        let ingredient = Self.mean(recipe.ingredients.compactMap { ingredients[$0] }.map(tanh))
        return max(-1, min(1, 0.6 * direct + 0.25 * tag + 0.15 * ingredient))
    }

    private static func mean(_ values: [Double]) -> Double {
        values.isEmpty ? 0 : values.reduce(0, +) / Double(values.count)
    }
}

// MARK: - Household

nonisolated struct HouseholdTaste: Sendable {
    struct Member: Sendable, Equatable {
        var id: UUID
        var name: String
    }

    var members: [Member]
    var profiles: [UUID: TasteProfile]
    /// Who gets the fairness boost: has voted, and their last 👍 is the oldest, at least `fairnessDays` ago.
    var fairnessMemberID: UUID?

    static let fairnessDays = 3
    /// Added on top of the sum for the fairness member's own liking.
    static let fairnessBoost = 1.0

    static let empty = HouseholdTaste(members: [], profiles: [:], fairnessMemberID: nil)

    var isEmpty: Bool { profiles.values.allSatisfy { $0.voteCount == 0 } }

    init(members: [Member], profiles: [UUID: TasteProfile], fairnessMemberID: UUID?) {
        self.members = members
        self.profiles = profiles
        self.fairnessMemberID = fairnessMemberID
    }

    init(members: [Member], events: [TasteEvent], now: Date, calendar: Calendar = .current) {
        let ids = Set(members.map(\.id))
        let byMember = Dictionary(grouping: events.filter { ids.contains($0.memberID) }, by: \.memberID)
        var profiles: [UUID: TasteProfile] = [:]
        for member in members { profiles[member.id] = TasteProfile.build(byMember[member.id] ?? [], now: now) }
        self.members = members
        self.profiles = profiles
        self.fairnessMemberID = Self.fairnessMember(members: members, profiles: profiles, now: now, calendar: calendar)
    }

    static func fairnessMember(members: [Member], profiles: [UUID: TasteProfile], now: Date, calendar: Calendar) -> UUID? {
        let today = calendar.startOfDay(for: now)
        guard members.count > 1,
              let cutoff = calendar.date(byAdding: .day, value: -fairnessDays, to: today) else { return nil }
        let waiting = members.compactMap { member -> (id: UUID, since: Date, name: String)? in
            guard let profile = profiles[member.id], profile.voteCount > 0 else { return nil }
            let since = profile.lastFavourite.map { calendar.startOfDay(for: $0) } ?? .distantPast
            return since <= cutoff ? (member.id, since, member.name) : nil
        }
        return waiting.min { ($0.since, $0.name) < ($1.since, $1.name) }?.id
    }

    func name(of id: UUID) -> String? { members.first { $0.id == id }?.name }

    /// Sum of everyone's predicted liking, plus the fairness boost. 0 without votes.
    func score(_ recipe: TasteRecipe) -> Double {
        var total = 0.0
        for member in members { total += profiles[member.id]?.predict(recipe) ?? 0 }
        if let fairnessMemberID, let fair = profiles[fairnessMemberID] {
            total += Self.fairnessBoost * max(0, fair.predict(recipe))
        }
        return total
    }

    /// Short reasons for a suggestion: who liked it, who's waiting for a favourite.
    func reasons(for recipe: TasteRecipe) -> [String] {
        var reasons: [String] = []
        let fans = members.filter { (profiles[$0.id]?.recipes[recipe.key] ?? 0) > 0.3 }.map(\.name)
        if !fans.isEmpty { reasons.append("\(ListFormatter.localizedString(byJoining: fans)) liked it") }
        if let fairnessMemberID, let name = name(of: fairnessMemberID),
           (profiles[fairnessMemberID]?.predict(recipe) ?? 0) > 0.2 {
            reasons.append("\(name) hasn't had a favourite in a while")
        }
        return reasons
    }

    /// The Worker truncates hints at 400 characters; stay under it by dropping titles, not cutting mid-list.
    static let maxHintLength = 380

    static func hint(_ prefix: String, titles: [String]) -> String? {
        var text = prefix
        var count = 0
        for title in titles {
            var title = title
            let separator = count == 0 ? "" : ", "
            let room = maxHintLength - text.count - separator.count
            if title.count > room {
                guard count == 0, room > 1 else { break }
                title = String(title.prefix(room - 1)) + "…"
            }
            text += separator + title
            count += 1
        }
        return count == 0 ? nil : text
    }

    /// Tastes for the AI prompt, without names.
    func promptHints(titles: [String: String], limit: Int = 6) -> [String] {
        var totals: [String: Double] = [:]
        for profile in profiles.values { for (key, value) in profile.recipes { totals[key, default: 0] += value } }
        let liked = totals.filter { $0.value > 0.3 }.sorted { $0.value > $1.value }.compactMap { titles[$0.key] }.prefix(limit)
        let disliked = totals.filter { $0.value < -0.3 }.sorted { $0.value < $1.value }.compactMap { titles[$0.key] }.prefix(limit)
        var hints: [String] = []
        if let hint = Self.hint("The household liked: ", titles: Array(liked)) { hints.append(hint) }
        if let hint = Self.hint("The household disliked: ", titles: Array(disliked)) { hints.append(hint) }
        if let fairnessMemberID, let profile = profiles[fairnessMemberID] {
            let theirs = profile.recipes.filter { $0.value > 0.3 }.sorted { $0.value > $1.value }.compactMap { titles[$0.key] }.prefix(3)
            if !theirs.isEmpty {
                if let hint = Self.hint("One person hasn't had a favourite lately; prefer dishes like: ", titles: Array(theirs)) {
                    hints.append(hint)
                }
            }
        }
        return hints
    }
}

// MARK: - Fairness hint

nonisolated struct FairnessHint: Equatable, Sendable {
    var memberID: UUID
    var name: String
    /// Day of their last 👍.
    var since: Date
    var recipeID: UUID
    var recipeTitle: String
    var likes: Int

    struct Candidate: Sendable {
        var id: UUID
        var title: String
        /// Resolved 👍 per member on meals with this recipe.
        var likesByMember: [UUID: Int]
    }

    /// The fairness member's most-liked recipe that is allowed and not planned already.
    static func make(household: HouseholdTaste, candidates: [Candidate]) -> FairnessHint? {
        guard let id = household.fairnessMemberID, let name = household.name(of: id),
              let since = household.profiles[id]?.lastFavourite else { return nil }
        let best = candidates
            .compactMap { c -> (Candidate, Int)? in
                let likes = c.likesByMember[id] ?? 0
                return likes > 0 ? (c, likes) : nil
            }
            .max { ($0.1, $1.0.title) < ($1.1, $0.0.title) }
        guard let (recipe, likes) = best else { return nil }
        return FairnessHint(memberID: id, name: name, since: since, recipeID: recipe.id, recipeTitle: recipe.title, likes: likes)
    }

    /// "Mia hasn't had a favourite since Monday"
    func headline(now: Date = Date(), calendar: Calendar = .current) -> String {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: since), to: calendar.startOfDay(for: now)).day ?? 0
        let when = days < 7 ? since.formatted(.dateTime.weekday(.wide)) : since.formatted(.dateTime.day().month(.abbreviated))
        return "\(name) hasn't had a favourite since \(when)"
    }

    /// "Mia 👍 twice"
    var likesText: String {
        switch likes {
        case 1: "\(name) 👍 once"
        case 2: "\(name) 👍 twice"
        default: "\(name) 👍 \(likes) times"
        }
    }
}

// MARK: - Meal time

nonisolated enum MealTiming {
    /// Rough hour a slot is eaten; "How was it?" appears after it.
    static func hour(_ type: MealType) -> Int {
        switch type {
        case .breakfast: 8
        case .lunch: 12
        case .snack: 15
        case .dinner: 18
        }
    }

    /// Votable once the meal's time has passed (any earlier day, or today after its hour).
    static func hasHappened(_ type: MealType, on date: Date, now: Date = Date(), calendar: Calendar = .current) -> Bool {
        let day = calendar.startOfDay(for: date)
        let today = calendar.startOfDay(for: now)
        if day < today { return true }
        guard day == today else { return false }
        return calendar.component(.hour, from: now) >= hour(type)
    }

    /// Context menus allow voting on any meal up to today.
    static func isVotable(on date: Date, now: Date = Date(), calendar: Calendar = .current) -> Bool {
        calendar.startOfDay(for: date) <= calendar.startOfDay(for: now)
    }
}
