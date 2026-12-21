//
//  AdminPublisher.swift
//  KitchenOS
//
//  Created by Daniel Gergely on 3/21/26.
//
//  Debug builds only: publishes a cookbook to the Recipe Store through the Worker's
//  /v1/admin/publish with the admin token kept in the Keychain (Settings → Developer).
//
#if DEBUG
import Foundation
import UIKit
import SwiftData

enum AdminPublishError: LocalizedError {
    case noToken
    case exportFailed

    var errorDescription: String? {
        switch self {
        case .noToken: return "No admin token. Turn on Admin Mode in Settings first."
        case .exportFailed: return "Couldn't export the cookbook."
        }
    }
}

class AdminPublishService {
    static let shared = AdminPublishService()

    func publishBookToStore(book: RecipeBook, price: Double = 0.0) async throws {
        guard let token = KeychainStore.string(for: .adminToken) else { throw AdminPublishError.noToken }

        let recipes = book.recipes ?? []
        guard let exportURL = DataExchangeService.generateExportFile(
            from: recipes, books: [book], filename: "\(UUID().uuidString).json"
        ) else { throw AdminPublishError.exportFailed }
        defer { try? FileManager.default.removeItem(at: exportURL) }
        let backup = try JSONSerialization.jsonObject(with: Data(contentsOf: exportURL))

        var body: [String: Any] = [
            "title": book.title,
            "description": book.desc ?? "A wonderful collection of recipes.",
            "author": "Admin",
            "price": price,
            "backup": backup,
        ]
        if let cover = book.image.flatMap(Self.compressedImage) {
            body["cover"] = cover
        }
        body["previews"] = recipes.prefix(5).map { recipe -> [String: Any] in
            var preview: [String: Any] = [
                "title": recipe.title,
                "timeMinutes": recipe.prepTime.totalMinutes,
                "category": recipe.type.rawValue,
            ]
            if let image = recipe.image.flatMap(Self.compressedImage) { preview["image"] = image }
            return preview
        }

        let response = try await MealOSAPIClient.shared.adminPublish(
            token: token, body: JSONSerialization.data(withJSONObject: body)
        )
        book.storefrontId = response.id
        try? book.modelContext?.save()
    }

    private static func compressedImage(_ data: Data) -> [String: String]? {
        guard let jpeg = UIImage(data: data)?.jpegData(compressionQuality: 0.3) else { return nil }
        return ["base64": jpeg.base64EncodedString(), "contentType": "image/jpeg"]
    }
}
#endif
