//
//  SharedPlanTests.swift
//  KitchenOSTests
//

import Testing
import Foundation
import CloudKit
import UIKit
@testable import KitchenOS

@MainActor
struct SharedMealPayloadTests {

    private func bigImage() -> Data {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 2000, height: 1500))
        let image = renderer.image { ctx in
            for i in 0..<200 {
                UIColor(hue: CGFloat(i) / 200, saturation: 1, brightness: 1, alpha: 1).setFill()
                ctx.fill(CGRect(x: i * 10, y: 0, width: 10, height: 1500))
            }
        }
        return image.pngData()!
    }

    private func recipe(image: Data?) -> TransferRecipe {
        TransferRecipe(
            title: "Risotto", summary: "", instructions: "Stir.", imageData: image,
            typeRawValue: "Main Dish", prepTime: 5, cookTime: 20,
            ingredients: [TransferIngredient(name: "Rice", amount: 200, unitRawValue: "g",
                                             categoryRawValue: "food", desc: nil, icon: nil,
                                             imageData: image, calories: nil, tags: [])],
            tags: [], bookId: nil
        )
    }

    @Test func snapshotDropsAllImagesAndKeepsRecipe() throws {
        let image = bigImage()
        let full = try JSONEncoder().encode(recipe(image: image))

        let payload = SharedMealPayload.prepare(recipeData: full)
        let snapshot = try #require(payload.snapshot)
        let decoded = try #require(TransferRecipe.decode(from: snapshot))
        #expect(decoded.imageData == nil)
        #expect(decoded.ingredients.allSatisfy { $0.imageData == nil })
        #expect(decoded.title == "Risotto")
        #expect(decoded.ingredients.first?.name == "Rice")
        #expect(snapshot.count < 10_000)

        let thumb = try #require(payload.thumbnail)
        #expect(thumb.count < 100_000)
        let thumbImage = try #require(UIImage(data: thumb))
        #expect(max(thumbImage.size.width * thumbImage.scale, thumbImage.size.height * thumbImage.scale) <= 320)
    }

    @Test func noRecipeMeansNoPayload() {
        let payload = SharedMealPayload.prepare(recipeData: nil)
        #expect(payload.snapshot == nil && payload.thumbnail == nil)
    }

    @Test func legacySnapshotWithImageStillDecodes() throws {
        let legacy = try JSONEncoder().encode(recipe(image: Data([1, 2, 3])))
        let decoded = try #require(TransferRecipe.decode(from: legacy))
        #expect(decoded.imageData == Data([1, 2, 3]))
    }
}
