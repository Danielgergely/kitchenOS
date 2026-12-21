//
//  DataExchangeTests.swift
//  KitchenOSTests
//

import Foundation
import Testing
import SwiftData
@testable import KitchenOS

@MainActor
struct DataExchangeTests {
    let container: ModelContainer
    let context: ModelContext

    init() throws {
        container = try ModelContainer(
            for: Schema(versionedSchema: SchemaV1.self),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        context = ModelContext(container)
    }

    private func recipe(_ title: String, image: Data? = nil) -> Recipe {
        let ingredient = Ingredient(id: UUID(), name: "Flour", amount: 200, unit: .g, image: image, tags: [])
        return Recipe(title: title, summary: "s", instructions: "i", image: image, ingredients: [ingredient])
    }

    @Test func planSnapshotHasNoImageBytes() throws {
        let r = recipe("Pancakes", image: Data(repeating: 7, count: 50_000))
        context.insert(r)

        let data = try #require(DataExchangeService.planSnapshot(r))
        let transfer = try #require(TransferRecipe.decode(from: data))
        #expect(transfer.title == "Pancakes")
        #expect(transfer.imageData == nil)
        #expect(transfer.ingredients.first?.imageData == nil)
        #expect(data.count < 5_000)

        // Snapshots written by older builds (with image bytes) still decode.
        let old = try #require(DataExchangeService.snapshotRecipe(r))
        #expect(TransferRecipe.decode(from: old)?.imageData?.count == 50_000)
    }
}
