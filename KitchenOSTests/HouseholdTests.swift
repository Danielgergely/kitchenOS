//
//  HouseholdTests.swift
//  KitchenOSTests
//
//  Household vote: which vote counts, taste math, fairness, and ranking.
//

import Foundation
import Testing
import SwiftData
@testable import KitchenOS

struct VoteResolverTests {
    let mia = UUID(), tom = UUID()
    let t0 = Date(timeIntervalSince1970: 1_000_000)

    @Test func lastWriteWinsPerMember() {
        let votes = [
            VoteRecord(memberID: mia, value: 1, createdAt: t0),
            VoteRecord(memberID: mia, value: -1, createdAt: t0.addingTimeInterval(10)),
            VoteRecord(memberID: tom, value: 1, createdAt: t0.addingTimeInterval(5)),
        ]
        #expect(VoteResolver.resolve(votes) == [mia: -1, tom: 1])
        #expect(VoteResolver.resolve(votes.reversed()) == [mia: -1, tom: 1], "order doesn't matter")
    }

    @Test func clearedVoteDropsOutAndTiesAreDeterministic() {
        let cleared = [
            VoteRecord(memberID: mia, value: 1, createdAt: t0),
            VoteRecord(memberID: mia, value: 0, createdAt: t0.addingTimeInterval(1)),
        ]
        #expect(VoteResolver.resolve(cleared).isEmpty)
        let tie = [VoteRecord(memberID: mia, value: -1, createdAt: t0), VoteRecord(memberID: mia, value: 1, createdAt: t0)]
        #expect(VoteResolver.resolve(tie) == [mia: 1])
        #expect(VoteResolver.resolve(tie.reversed()) == [mia: 1])
    }
}

struct TasteProfileTests {
    let now = Date(timeIntervalSince1970: 2_000_000_000)
    let mia = UUID(), tom = UUID()

    func recipe(_ key: String, tags: [String] = [], ingredients: [String] = []) -> TasteRecipe {
        TasteRecipe(key: key, tags: tags, ingredients: ingredients)
    }

    func daysAgo(_ days: Double) -> Date { now.addingTimeInterval(-days * 86_400) }

    @Test func decayHalvesEveryHalfLife() {
        #expect(TasteProfile.weight(age: 0) == 1)
        #expect(abs(TasteProfile.weight(age: TasteProfile.halfLifeDays * 86_400) - 0.5) < 1e-9)
        #expect(abs(TasteProfile.weight(age: 2 * TasteProfile.halfLifeDays * 86_400) - 0.25) < 1e-9)
        #expect(TasteProfile.weight(age: -100) == 1, "future dates don't count more")
    }

    @Test func profileSumsDecayedVotesPerRecipeTagAndIngredient() {
        let pasta = recipe("pasta", tags: ["Italian"], ingredients: ["lemon", "pasta"])
        let profile = TasteProfile.build([
            TasteEvent(memberID: mia, value: 1, date: daysAgo(0), recipe: pasta),
            TasteEvent(memberID: mia, value: 1, date: daysAgo(60), recipe: pasta),
            TasteEvent(memberID: mia, value: -1, date: daysAgo(1), recipe: recipe("fish", tags: ["italian"])),
        ], now: now)
        #expect(abs(profile.recipes["pasta"]! - 1.5) < 1e-9)
        #expect(abs(profile.tags["italian"]! - (1.5 - TasteProfile.weight(age: 86_400))) < 1e-9, "tags compare case-insensitively")
        #expect(abs(profile.ingredients["lemon"]! - 1.5) < 1e-9)
        #expect(profile.lastFavourite == now)
        #expect(profile.voteCount == 3)
    }

    @Test func predictionPrefersTheRecipeThenTagsThenIngredients() {
        let profile = TasteProfile.build([
            TasteEvent(memberID: mia, value: 1, date: now, recipe: recipe("pasta", tags: ["italian"], ingredients: ["lemon"])),
        ], now: now)
        let same = profile.predict(recipe("pasta", tags: ["italian"], ingredients: ["lemon"]))
        let sameTag = profile.predict(recipe("risotto", tags: ["Italian"]))
        let sameIngredient = profile.predict(recipe("tart", ingredients: ["lemon"]))
        let unknown = profile.predict(recipe("curry"))
        #expect(same > sameTag && sameTag > sameIngredient && sameIngredient > unknown)
        #expect(unknown == 0)
        #expect(same <= 1)
    }

    @Test func oldVotesCountLessThanNewOnes() {
        let profile = TasteProfile.build([
            TasteEvent(memberID: mia, value: 1, date: daysAgo(200), recipe: recipe("old")),
            TasteEvent(memberID: mia, value: 1, date: daysAgo(1), recipe: recipe("new")),
        ], now: now)
        #expect(profile.predict(recipe("new")) > profile.predict(recipe("old")))
    }
}

struct HouseholdTasteTests {
    let calendar = Calendar(identifier: .gregorian)
    let now = Date(timeIntervalSince1970: 2_000_000_000)
    let mia = UUID(), tom = UUID(), ana = UUID()

    var members: [HouseholdTaste.Member] {
        [.init(id: mia, name: "Mia"), .init(id: tom, name: "Tom"), .init(id: ana, name: "Ana")]
    }

    func daysAgo(_ days: Int) -> Date { now.addingTimeInterval(-Double(days) * 86_400) }
    func r(_ key: String) -> TasteRecipe { TasteRecipe(key: key, tags: [], ingredients: []) }

    @Test func fairnessPicksWhoWaitedLongestForAFavourite() {
        let taste = HouseholdTaste(members: members, events: [
            TasteEvent(memberID: mia, value: 1, date: daysAgo(6), recipe: r("pasta")),
            TasteEvent(memberID: mia, value: -1, date: daysAgo(1), recipe: r("fish")),
            TasteEvent(memberID: tom, value: 1, date: daysAgo(1), recipe: r("fish")),
            TasteEvent(memberID: ana, value: 1, date: daysAgo(4), recipe: r("tacos")),
        ], now: now, calendar: calendar)
        #expect(taste.fairnessMemberID == mia)
    }

    @Test func noFairnessMemberWhenEveryoneIsHappyOrAlone() {
        let happy = HouseholdTaste(members: members, events: [
            TasteEvent(memberID: mia, value: 1, date: daysAgo(1), recipe: r("pasta")),
            TasteEvent(memberID: tom, value: 1, date: daysAgo(2), recipe: r("pasta")),
        ], now: now, calendar: calendar)
        #expect(happy.fairnessMemberID == nil, "Ana never voted, so she isn't waiting")
        let alone = HouseholdTaste(members: [.init(id: mia, name: "Mia")], events: [
            TasteEvent(memberID: mia, value: 1, date: daysAgo(20), recipe: r("pasta")),
        ], now: now, calendar: calendar)
        #expect(alone.fairnessMemberID == nil)
    }

    @Test func onlyDownvotesMeansWaitingSinceForever() {
        let taste = HouseholdTaste(members: members, events: [
            TasteEvent(memberID: mia, value: -1, date: daysAgo(1), recipe: r("fish")),
            TasteEvent(memberID: tom, value: 1, date: daysAgo(10), recipe: r("fish")),
        ], now: now, calendar: calendar)
        #expect(taste.fairnessMemberID == mia)
    }

    @Test func scoreSumsMembersAndBoostsTheFairnessMember() {
        let taste = HouseholdTaste(members: members, events: [
            TasteEvent(memberID: mia, value: 1, date: daysAgo(8), recipe: r("pasta")),
            TasteEvent(memberID: tom, value: 1, date: daysAgo(1), recipe: r("tacos")),
            TasteEvent(memberID: ana, value: -1, date: daysAgo(1), recipe: r("pasta")),
            TasteEvent(memberID: ana, value: 1, date: daysAgo(1), recipe: r("soup")),
        ], now: now, calendar: calendar)
        #expect(taste.fairnessMemberID == mia)
        let mias = taste.profiles[mia]!.predict(r("pasta"))
        let anas = taste.profiles[ana]!.predict(r("pasta"))
        #expect(abs(taste.score(r("pasta")) - (mias + anas + HouseholdTaste.fairnessBoost * mias)) < 1e-9)
        #expect(taste.score(r("unknown")) == 0)
        #expect(taste.reasons(for: r("pasta")).contains("Mia hasn't had a favourite in a while"))
    }

    @Test func hintsCarryTastesButNoNames() {
        let taste = HouseholdTaste(members: members, events: [
            TasteEvent(memberID: mia, value: 1, date: daysAgo(8), recipe: r("pasta")),
            TasteEvent(memberID: tom, value: -1, date: daysAgo(1), recipe: r("fish")),
            TasteEvent(memberID: tom, value: 1, date: daysAgo(1), recipe: r("tacos")),
        ], now: now, calendar: calendar)
        let hints = taste.promptHints(titles: ["pasta": "Pasta al limone", "fish": "Fish pie", "tacos": "Tacos"])
        #expect(hints.contains { $0.contains("liked") && $0.contains("Pasta al limone") })
        #expect(hints.contains { $0.contains("disliked") && $0.contains("Fish pie") })
        #expect(hints.contains { $0.contains("hasn't had a favourite") && $0.contains("Pasta al limone") })
        #expect(!hints.joined().contains("Mia") && !hints.joined().contains("Tom"))
    }

    @Test func hintsStayUnderTheWorkerLimit() {
        let long = String(repeating: "Pasta ", count: 100)
        var titles: [String: String] = [:]
        var events: [TasteEvent] = []
        for i in 0..<6 {
            titles["k\(i)"] = "Dish \(i) " + String(repeating: "x", count: 100)
            events.append(TasteEvent(memberID: mia, value: 1, date: daysAgo(1), recipe: r("k\(i)")))
        }
        let taste = HouseholdTaste(members: members, events: events, now: now, calendar: calendar)
        let hints = taste.promptHints(titles: titles)
        #expect(!hints.isEmpty)
        #expect(hints.allSatisfy { $0.count <= 380 })
        #expect(HouseholdTaste.hint("Liked: ", titles: [long])?.hasSuffix("…") == true)
        #expect(HouseholdTaste.hint("Liked: ", titles: [long])!.count <= 380)
        #expect(HouseholdTaste.hint("Liked: ", titles: ["A", "B"]) == "Liked: A, B")
    }

    @Test func fairnessHintPicksTheirMostLikedRecipe() {
        let taste = HouseholdTaste(members: members, events: [
            TasteEvent(memberID: mia, value: 1, date: daysAgo(5), recipe: r("pasta")),
            TasteEvent(memberID: tom, value: 1, date: daysAgo(1), recipe: r("tacos")),
        ], now: now, calendar: calendar)
        let pasta = UUID(), salad = UUID()
        let hint = FairnessHint.make(household: taste, candidates: [
            .init(id: salad, title: "Salad", likesByMember: [mia: 1, tom: 3]),
            .init(id: pasta, title: "Pasta al limone", likesByMember: [mia: 2]),
        ])
        #expect(hint?.recipeID == pasta)
        #expect(hint?.likesText == "Mia 👍 twice")
        let headline = hint?.headline(now: now, calendar: calendar) ?? ""
        #expect(headline.hasPrefix("Mia hasn't had a favourite since "))
        #expect(headline.hasSuffix(daysAgo(5).formatted(.dateTime.weekday(.wide))))
        #expect(FairnessHint.make(household: taste, candidates: [.init(id: salad, title: "Salad", likesByMember: [tom: 3])]) == nil)
    }

    @Test func mealTiming() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let morning = cal.date(from: DateComponents(year: 2026, month: 12, day: 21, hour: 10))!
        let today = cal.startOfDay(for: morning)
        #expect(MealTiming.hasHappened(.breakfast, on: today, now: morning, calendar: cal))
        #expect(!MealTiming.hasHappened(.dinner, on: today, now: morning, calendar: cal))
        #expect(MealTiming.hasHappened(.dinner, on: today.addingTimeInterval(-86_400), now: morning, calendar: cal))
        #expect(!MealTiming.isVotable(on: today.addingTimeInterval(86_400), now: morning, calendar: cal))
        #expect(MealTiming.isVotable(on: today, now: morning, calendar: cal))
    }
}

@MainActor
struct HouseholdStoreTests {
    let context: ModelContext

    init() throws {
        let schema = Schema(versionedSchema: CurrentSchema.self)
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true))
        context = ModelContext(container)
    }

    private func meal(_ recipe: Recipe?, daysAgo: Int = 1, _ type: MealType = .dinner) -> PlannedMeal {
        let date = Calendar.current.date(byAdding: .day, value: -daysAgo, to: Calendar.current.startOfDay(for: Date()))!
        let day = Day(date: date)
        context.insert(day)
        let meal = PlannedMeal(type: type, day: day, recipe: recipe)
        context.insert(meal)
        return meal
    }

    private func recipe(_ title: String, _ ingredients: [String] = []) -> Recipe {
        let recipe = Recipe(title: title, ingredients: ingredients.map { Ingredient(id: UUID(), name: $0, tags: []) })
        context.insert(recipe)
        return recipe
    }

    @Test func meIsCreatedOnceAndTwinsCollapse() throws {
        #expect(HouseholdStore.ensureMe(in: context))
        #expect(!HouseholdStore.ensureMe(in: context))
        // A twin synced from another device.
        let twin = HouseholdMember(id: HouseholdMember.meID, name: "Daniel", isMe: true)
        twin.createdAt = .distantFuture
        context.insert(twin)
        context.insert(HouseholdMember(name: "Mia", sortOrder: 1))
        let roster = HouseholdStore.roster(try context.fetch(FetchDescriptor<HouseholdMember>()))
        #expect(roster.map(\.name) == ["Me", "Mia"])
    }

    @Test func setVoteKeepsOneVerdictPerMemberAndClears() {
        let mia = UUID()
        let dinner = meal(recipe("Pasta"))
        HouseholdStore.setVote(1, member: mia, on: dinner, in: context)
        HouseholdStore.setVote(-1, member: mia, on: dinner, in: context)
        #expect(dinner.votes?.count == 1)
        #expect(HouseholdStore.resolvedVotes(dinner) == [mia: -1])
        #expect(dinner.votes?.first?.recipeID == dinner.recipe?.id)
        HouseholdStore.setVote(0, member: mia, on: dinner, in: context)
        #expect(HouseholdStore.resolvedVotes(dinner).isEmpty)
        #expect(dinner.votes?.count == 1, "cleared is a row, not a delete")
    }

    @Test func twinVoteRowsFromAnotherDeviceResolveByTime() {
        let mia = UUID()
        let dinner = meal(recipe("Pasta"))
        let older = MealVote(memberID: mia, value: 1, recipeID: nil, meal: dinner, createdAt: Date(timeIntervalSinceNow: -60))
        let newer = MealVote(memberID: mia, value: -1, recipeID: nil, meal: dinner, createdAt: Date())
        context.insert(older)
        context.insert(newer)
        dinner.votes = [older, newer]
        #expect(HouseholdStore.resolvedVotes(dinner) == [mia: -1])
        HouseholdStore.setVote(1, member: mia, on: dinner, in: context)
        #expect(HouseholdStore.resolvedVotes(dinner) == [mia: 1])
    }

    @Test func learningSurvivesARemovedRecipe() {
        let mia = HouseholdMember(name: "Mia")
        context.insert(mia)
        let pasta = recipe("Pasta")
        let id = pasta.id
        let dinner = meal(pasta)
        HouseholdStore.setVote(1, member: mia.id, on: dinner, in: context)
        dinner.recipe = nil
        let taste = HouseholdStore.taste(members: [mia], meals: [dinner])
        #expect((taste.profiles[mia.id]?.recipes[id.uuidString] ?? 0) > 0)
    }

    @Test func fairnessHintSkipsPlannedAndUnsafeRecipes() {
        let mia = HouseholdMember(name: "Mia"), tom = HouseholdMember(name: "Tom")
        context.insert(mia); context.insert(tom)
        let satay = recipe("Satay", ["peanuts"]), pasta = recipe("Pasta al limone", ["lemon"]), tacos = recipe("Tacos")
        for d in [6, 7] { HouseholdStore.setVote(1, member: mia.id, on: meal(satay, daysAgo: d), in: context) }
        HouseholdStore.setVote(1, member: mia.id, on: meal(pasta, daysAgo: 5), in: context)
        HouseholdStore.setVote(1, member: tom.id, on: meal(tacos, daysAgo: 1), in: context)
        let meals = (try? context.fetch(FetchDescriptor<PlannedMeal>())) ?? []
        let taste = HouseholdStore.taste(members: [mia, tom], meals: meals)
        #expect(taste.fairnessMemberID == mia.id)

        let prefs = UserPreferences(allergies: ["peanuts"])
        let hint = HouseholdStore.fairnessHint(taste: taste, meals: meals, recipes: [satay, pasta, tacos], preferences: prefs)
        #expect(hint?.recipeTitle == "Pasta al limone", "Satay has more likes but Mia's allergy list blocks it")

        _ = meal(pasta, daysAgo: -2)
        let planned = (try? context.fetch(FetchDescriptor<PlannedMeal>())) ?? []
        #expect(HouseholdStore.fairnessHint(taste: taste, meals: planned, recipes: [satay, pasta, tacos], preferences: prefs) == nil)
    }

    @Test func recommenderRanksByHouseholdWithFairnessAndDietaryFilter() {
        let mia = HouseholdMember(name: "Mia"), tom = HouseholdMember(name: "Tom")
        context.insert(mia); context.insert(tom)
        let pasta = recipe("Pasta al limone"), tacos = recipe("Tacos"), satay = recipe("Satay", ["peanuts"])
        // Mia: last 👍 six days ago (pasta); Tom: 👍 tacos yesterday. Both 👍 satay long ago.
        HouseholdStore.setVote(1, member: mia.id, on: meal(pasta, daysAgo: 6), in: context)
        HouseholdStore.setVote(1, member: tom.id, on: meal(tacos, daysAgo: 1), in: context)
        let old = meal(satay, daysAgo: 7)
        HouseholdStore.setVote(1, member: mia.id, on: old, in: context)
        HouseholdStore.setVote(1, member: tom.id, on: old, in: context)
        HouseholdStore.setVote(1, member: tom.id, on: meal(satay, daysAgo: 2), in: context)
        let meals = (try? context.fetch(FetchDescriptor<PlannedMeal>())) ?? []
        let taste = HouseholdStore.taste(members: [mia, tom], meals: meals)
        #expect(taste.fairnessMemberID == mia.id)

        func pref(_ r: Recipe, _ t: HouseholdTaste = taste) -> Double {
            RuleBasedRecommender.preference(r, preferences: nil, recentTitles: [], household: t).score
        }
        #expect(pref(pasta) > pref(tacos), "equal single likes: the fairness boost lifts Mia's")
        var noBoost = taste
        noBoost.fairnessMemberID = nil
        #expect(abs(pref(pasta, noBoost) - pref(tacos, noBoost)) < 0.05)
        #expect(pref(satay) > pref(pasta), "liked by both")

        let prefs = UserPreferences(allergies: ["peanut"])
        for _ in 0..<5 {
            let picks = RuleBasedRecommender.recommend(
                context: RecommendationContext(mealType: .dinner), preferences: prefs,
                upcomingMeals: [], pastMeals: [], availableRecipes: [satay, tacos, pasta], household: taste, count: 3)
            #expect(Set(picks.map(\.recipeId)) == [pasta.id, tacos.id], "the household favourite is still filtered by allergies")
        }
    }

    @Test func leftoverSuggestionsUseHouseholdPreference() {
        let mia = HouseholdMember(name: "Mia")
        context.insert(mia)
        let liked = recipe("Liked"), disliked = recipe("Disliked")
        HouseholdStore.setVote(1, member: mia.id, on: meal(liked), in: context)
        HouseholdStore.setVote(-1, member: mia.id, on: meal(disliked, daysAgo: 2), in: context)
        let taste = HouseholdStore.taste(members: [mia], meals: (try? context.fetch(FetchDescriptor<PlannedMeal>())) ?? [])
        let up = RuleBasedRecommender.preference(liked, preferences: nil, recentTitles: [], household: taste).score
        let down = RuleBasedRecommender.preference(disliked, preferences: nil, recentTitles: [], household: taste).score
        #expect(up > 0 && down < 0)
    }

    @Test func dedupMovesVotesToTheKeptMeal() throws {
        let pasta = recipe("Pasta")
        let date = Calendar.current.startOfDay(for: Date())
        let first = Day(date: date), second = Day(date: date.addingTimeInterval(1))
        context.insert(first); context.insert(second)
        let kept = PlannedMeal(type: .dinner, day: first, recipe: pasta)
        let twin = PlannedMeal(type: .dinner, day: second, recipe: pasta)
        context.insert(kept); context.insert(twin)
        let mia = UUID()
        HouseholdStore.setVote(1, member: mia, on: twin, in: context)
        try context.save()
        #expect(RecordDeduplicator.run(in: context))
        let meals = try context.fetch(FetchDescriptor<PlannedMeal>())
        #expect(meals.count == 1)
        #expect(HouseholdStore.resolvedVotes(meals[0]) == [mia: 1])
    }
}
