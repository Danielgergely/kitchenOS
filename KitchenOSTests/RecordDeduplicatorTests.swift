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

        let days = try allDays()
        #expect(days.count == 1)
        #expect(days[0].date == morning)
        #expect(Set((days[0].plannedMeals ?? []).map(\.displayTitle)) == ["Soup", "Salad"])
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

    @Test func leavesIndistinguishableDaysAlone() throws {
        let start = Calendar.current.startOfDay(for: Date())
        day(start, meals: [(.dinner, "Soup")])
        day(start, meals: [(.dinner, "Soup")])
        try context.save()

        #expect(!RecordDeduplicator.run(in: context))
        #expect(try allDays().count == 2)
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

        let prefs = try context.fetch(FetchDescriptor<UserPreferences>())
        #expect(prefs.count == 1)
        #expect(prefs[0].maxPrepTimeMinutes == 30)
        #expect(Set(prefs[0].allergies) == ["Peanut", "Gluten"])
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
