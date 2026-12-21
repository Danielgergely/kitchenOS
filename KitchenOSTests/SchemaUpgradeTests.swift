//
//  SchemaUpgradeTests.swift
//  KitchenOSTests
//
//  A store written with the shipped V1 schema must open under the current schema
//  through the migration plan, with the new fields at their defaults.
//

import Foundation
import Testing
import SwiftData
@testable import KitchenOS

@MainActor
struct SchemaUpgradeTests {

    @Test func v1StoreOpensAsCurrentSchema() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("upgrade.store")

        do {
            let schema = Schema(versionedSchema: SchemaV1.self)
            let container = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none))
            let context = ModelContext(container)
            let recipe = SchemaV1.Recipe()
            recipe.title = "Old Soup"
            context.insert(recipe)
            let day = SchemaV1.Day()
            context.insert(day)
            let meal = SchemaV1.PlannedMeal()
            meal.guestCount = 3
            meal.recipe = recipe
            meal.day = day
            context.insert(meal)
            try context.save()
        }

        let schema = Schema(versionedSchema: CurrentSchema.self)
        let container = try ModelContainer(for: schema, migrationPlan: MealOSMigrationPlan.self,
                                           configurations: ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none))
        let context = ModelContext(container)
        let recipe = try #require(try context.fetch(FetchDescriptor<Recipe>()).first)
        #expect(recipe.title == "Old Soup")
        #expect(recipe.servings == nil)
        let meal = try #require(try context.fetch(FetchDescriptor<PlannedMeal>()).first)
        #expect(meal.guestCount == 3 && !meal.makesExtra && meal.cookedAt == nil)
        #expect(meal.recipe?.title == "Old Soup")
        #expect((meal.votes ?? []).isEmpty)
        #expect(try context.fetchCount(FetchDescriptor<HouseholdMember>()) == 0)
    }
}
