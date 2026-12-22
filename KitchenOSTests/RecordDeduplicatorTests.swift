//
//  RecordDeduplicatorTests.swift
//  KitchenOSTests
//

import Foundation
import Testing
import SwiftData
@testable import KitchenOS

@MainActor
struct RecordDeduplicatorTests {
    let container: ModelContainer
    let context: ModelContext

    init() throws {
        container = try ModelContainer(
            for: Schema(versionedSchema: CurrentSchema.self),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        context = ModelContext(container)
    }

    private let morning = Calendar.current.date(bySettingHour: 8, minute: 0, second: 0, of: Date())!
    private let evening = Calendar.current.date(bySettingHour: 20, minute: 0, second: 0, of: Date())!

    @discardableResult
    private func day(_ date: Date, meals: [(MealType, String)] = []) -> Day {
        let d = Day(date: date)
        context.insert(d)
        for (type, title) in meals {
            let m = PlannedMeal(type: type, day: d, title: title)
            context.insert(m)
            d.plannedMeals?.append(m)
        }
        return d
    }

    private func allDays() throws -> [Day] { try context.fetch(FetchDescriptor<Day>()) }

    @Test func mergesDuplicateDaysOntoEarliest() throws {
        day(evening, meals: [(.dinner, "Soup")])
        day(morning, meals: [(.lunch, "Salad")])
        try context.save()

        #expect(RecordDeduplicator.run(in: context))

        // The emptied copy stays: deleting it would cascade to meals still syncing onto it.
        let days = try allDays()
        #expect(days.count == 2)
        let survivor = try #require(days.first { $0.date == morning })
        #expect(Set((survivor.plannedMeals ?? []).map(\.displayTitle)) == ["Soup", "Salad"])
        #expect(days.first { $0.date == evening }?.plannedMeals?.isEmpty == true)
        #expect(try context.fetch(FetchDescriptor<PlannedMeal>()).count == 2)
        #expect(!RecordDeduplicator.run(in: context))
    }

    @Test func aMealArrivingLateOnTheEmptiedCopyIsMovedNotLost() throws {
        let survivor = day(morning, meals: [(.lunch, "Salad")])
        let loser = day(evening)
        try context.save()
        RecordDeduplicator.run(in: context)

        let late = PlannedMeal(type: .dinner, day: loser, title: "Curry")
        context.insert(late)
        loser.plannedMeals?.append(late)
        #expect(RecordDeduplicator.run(in: context))
        #expect(late.day === survivor)
        #expect(try allDays().count == 2)
        #expect(try context.fetch(FetchDescriptor<PlannedMeal>()).count == 2)
    }

    @Test func survivorDoesNotDependOnFetchOrder() throws {
        // Same date (both created with startOfDay), so content decides.
        let start = Calendar.current.startOfDay(for: Date())
        let a = day(start, meals: [(.breakfast, "Oats")])
        let b = day(start, meals: [(.lunch, "Salad")])

        let first = [a, b].sorted(by: RecordDeduplicator.dayPrecedes)[0]
        let second = [b, a].sorted(by: RecordDeduplicator.dayPrecedes)[0]
        #expect(first === second)
        #expect(RecordDeduplicator.canonicalDay(in: [b, a], for: start) === first)
        #expect(RecordDeduplicator.canonicalDay(in: [a, b], for: start) === first)
    }

    @Test func twinsWithTheSameTimestampAreMovedNeverDeleted() throws {
        // Two devices can disagree on the survivor here, so nothing may be deleted.
        let start = Calendar.current.startOfDay(for: Date())
        day(start, meals: [(.dinner, "Soup"), (.lunch, "Salad")])
        let b = day(start, meals: [(.dinner, "Soup")])
        b.plannedMeals?.first?.ratingGiven = 5
        try context.save()

        #expect(RecordDeduplicator.run(in: context))
        let meals = try context.fetch(FetchDescriptor<PlannedMeal>())
        #expect(meals.count == 3)
        #expect(Set(meals.compactMap { $0.day.map(ObjectIdentifier.init) }).count == 1)
        #expect(meals.filter { $0.type == .dinner }.allSatisfy { $0.ratingGiven == 5 })
        #expect(try allDays().count == 2)
        #expect(!RecordDeduplicator.run(in: context))
    }

    @Test func votesOnAHiddenTwinMoveToTheVisibleOne() throws {
        let start = Calendar.current.startOfDay(for: Date())
        let a = day(start, meals: [(.dinner, "Soup")])
        let b = day(start, meals: [(.dinner, "Soup")])
        b.plannedMeals?.first?.ratingGiven = 5
        let member = UUID()
        for d in [a, b] {
            let meal = try #require(d.plannedMeals?.first)
            let vote = MealVote(memberID: member, value: d === a ? 1 : -1, recipeID: nil, meal: meal)
            context.insert(vote)
            meal.votes = [vote]
        }
        try context.save()

        #expect(RecordDeduplicator.run(in: context))
        let meals = try context.fetch(FetchDescriptor<PlannedMeal>())
        #expect(meals.count == 2)
        let shown = try #require(meals.first?.day?.meal(for: .dinner))
        let hidden = try #require(meals.first { $0 !== shown })
        #expect((hidden.votes ?? []).isEmpty)
        #expect((shown.votes ?? []).count == 2)
        #expect(HouseholdStore.events(from: meals).count == 1)
        // Whatever order the store returns the twins in.
        for order in [[shown, hidden], [hidden, shown]] {
            #expect(order.min(by: RecordDeduplicator.mealPrecedes) === shown)
        }
    }

    @Test func sameMealOnBothCopiesIsKeptOnceWithItsRating() throws {
        let survivor = day(morning, meals: [(.dinner, "Soup")])
        let loser = day(evening, meals: [(.dinner, "Soup")])
        loser.plannedMeals?.first?.ratingGiven = 4
        try context.save()

        RecordDeduplicator.run(in: context)

        let meals = try context.fetch(FetchDescriptor<PlannedMeal>())
        #expect(meals.count == 1)
        #expect(meals[0].day === survivor)
        #expect(meals[0].ratingGiven == 4)
    }

    @Test func differentDaysAreUntouched() throws {
        day(morning)
        day(Calendar.current.date(byAdding: .day, value: 1, to: morning)!)
        try context.save()

        #expect(!RecordDeduplicator.run(in: context))
        #expect(try allDays().count == 2)
    }

    @Test func mergesDuplicateProfilesKeepingAllergies() throws {
        let empty = UserPreferences()
        let filled = UserPreferences(allergies: ["Peanut"], maxPrepTimeMinutes: 30)
        let other = UserPreferences(allergies: ["Gluten"])
        [empty, filled, other].forEach { context.insert($0) }
        try context.save()

        #expect(RecordDeduplicator.canonicalPreferences([empty, other, filled]) === filled)
        #expect(RecordDeduplicator.run(in: context))

        // Never deleted (two devices could each delete the other's copy); every copy gets all allergies.
        let prefs = try context.fetch(FetchDescriptor<UserPreferences>())
        #expect(prefs.count == 3)
        #expect(prefs.allSatisfy { Set($0.allergies) == ["Peanut", "Gluten"] })
        #expect(RecordDeduplicator.canonicalPreferences(prefs)?.maxPrepTimeMinutes == 30)
        #expect(!RecordDeduplicator.run(in: context))
    }

    @Test func canonicalDayStaysPutWhenAMealIsAdded() throws {
        let start = Calendar.current.startOfDay(for: Date())
        let a = day(start), b = day(start)
        let canonical = try #require(RecordDeduplicator.canonicalDay(in: [a, b], for: start))
        let meal = PlannedMeal(type: .dinner, day: canonical, title: "Soup")
        context.insert(meal)
        canonical.plannedMeals?.append(meal)

        #expect(RecordDeduplicator.canonicalDay(in: [a, b], for: start) === canonical)
        #expect(RecordDeduplicator.canonicalDay(in: [b, a], for: start) === canonical)
    }
}
