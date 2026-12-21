//
//  SharedMealPayload.swift
//  KitchenOS
//
//  What a shared-plan meal stores about its recipe: an image-less snapshot plus a
//  small JPEG thumbnail, so a record never approaches CloudKit's 1 MB limit.
//

import Foundation
import ImageIO
import UniformTypeIdentifiers

enum SharedMealPayload {

    static let thumbnailMaxPixels = 320
    /// Instructions alone are never this big; anything larger is dropped rather than failing the save.
    static let snapshotByteLimit = 600_000

    /// Splits a full recipe snapshot (as produced by `DataExchangeService.snapshotRecipe`)
    /// into an image-less snapshot and a thumbnail of the recipe photo.
    static func prepare(recipeData: Data?) -> (snapshot: Data?, thumbnail: Data?) {
        guard let recipeData, let transfer = TransferRecipe.decode(from: recipeData) else {
            return (nil, nil)
        }
        let stripped = try? JSONEncoder().encode(transfer.withoutImages())
        let snapshot = (stripped?.count ?? .max) <= snapshotByteLimit ? stripped : nil
        return (snapshot, transfer.imageData.flatMap { thumbnail(from: $0) })
    }

    static func thumbnail(from imageData: Data, maxPixels: Int = thumbnailMaxPixels) -> Data? {
        guard let source = CGImageSourceCreateWithData(imageData as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: 0.7] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return out as Data
    }
}
