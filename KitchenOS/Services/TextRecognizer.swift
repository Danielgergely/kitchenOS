//
//  TextRecognizer.swift
//  KitchenOS
//
//  Reads the text in a photo with Apple's Vision framework. Runs on every
//  device, offline and for free — the first step of on-device recipe import,
//  whether the text then goes to Apple's on-device model or RecipeTextParser.
//

import UIKit
import Vision

nonisolated enum TextRecognizer {

    enum RecognitionError: LocalizedError {
        case unreadableImage
        case noText

        var errorDescription: String? {
            switch self {
            case .unreadableImage: return "Couldn't read the photo."
            case .noText: return "No text was found in the photo. Try a sharper, well-lit picture of the recipe."
            }
        }
    }

    /// The photo's lines of text in reading order.
    static func lines(in image: UIImage) async throws -> [String] {
        guard let cgImage = image.cgImage else { throw RecognitionError.unreadableImage }

        var request = RecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.automaticallyDetectsLanguage = true

        let observations = try await request.perform(on: cgImage, orientation: orientation(of: image))
        let lines = observations
            .compactMap { $0.topCandidates(1).first?.string.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard !lines.isEmpty else { throw RecognitionError.noText }
        return lines
    }

    /// Receipt rows: observations on the same line (name left, price right) joined left to right.
    static func receiptRows(in image: UIImage) async throws -> [String] {
        guard let cgImage = image.cgImage else { throw RecognitionError.unreadableImage }

        var request = RecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        request.automaticallyDetectsLanguage = true

        let observations = try await request.perform(on: cgImage, orientation: orientation(of: image))
        let fragments = observations.compactMap { observation -> TextFragment? in
            guard let text = observation.topCandidates(1).first?.string.trimmingCharacters(in: .whitespaces),
                  !text.isEmpty else { return nil }
            let box = observation.boundingBox.cgRect
            return TextFragment(text: text, minX: box.minX, minY: box.minY, maxY: box.maxY)
        }
        let rows = groupRows(fragments)
        guard !rows.isEmpty else { throw RecognitionError.noText }
        return rows
    }

    struct TextFragment: Equatable {
        let text: String
        let minX: Double
        /// Vision's normalized coordinates: y grows upwards.
        let minY: Double
        let maxY: Double
    }

    /// Top-to-bottom rows; a fragment joins a row when its vertical centre lies inside the row's band.
    static func groupRows(_ fragments: [TextFragment]) -> [String] {
        var rows: [[TextFragment]] = []
        for fragment in fragments.sorted(by: { ($0.minY + $0.maxY) > ($1.minY + $1.maxY) }) {
            let centre = (fragment.minY + fragment.maxY) / 2
            if let index = rows.lastIndex(where: { row in
                let first = row[0]
                return centre > first.minY && centre < first.maxY
            }) {
                rows[index].append(fragment)
            } else {
                rows.append([fragment])
            }
        }
        return rows.map { $0.sorted { $0.minX < $1.minX }.map(\.text).joined(separator: " ") }
    }

    /// Camera photos are stored sideways with an orientation flag; Vision needs
    /// that flag to read them upright.
    private static func orientation(of image: UIImage) -> CGImagePropertyOrientation {
        switch image.imageOrientation {
        case .up: return .up
        case .down: return .down
        case .left: return .left
        case .right: return .right
        case .upMirrored: return .upMirrored
        case .downMirrored: return .downMirrored
        case .leftMirrored: return .leftMirrored
        case .rightMirrored: return .rightMirrored
        @unknown default: return .up
        }
    }
}
