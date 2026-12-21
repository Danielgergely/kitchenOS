//
//  MealOSAPIModels.swift
//  KitchenOS
//
//  Request/response types of the mealos-api Worker (contracts: worker/API.md).
//

import Foundation

// MARK: - Errors

nonisolated struct QuotaExceeded: Decodable, Equatable, Sendable {
    let kind: String
    let plan: String
    let quota: Int
    let used: Int
    let resetsAt: Date?

    /// "recipe imports", "receipt scans", "suggestions".
    var noun: String {
        switch kind {
        case "recipe": return "recipe imports"
        case "receipt": return "receipt scans"
        case "recommend": return "suggestions"
        default: return "requests"
        }
    }
}

nonisolated enum MealOSAPIError: LocalizedError, Equatable {
    /// 429 quota_exceeded.
    case quotaExceeded(QuotaExceeded)
    /// 429 rate_limited.
    case rateLimited(retryAfter: Int?)
    /// 401 that survived the one re-attest / retry.
    case unauthorized(code: String, message: String)
    /// No App Attest on this device and no debug bypass.
    case unavailable
    /// DCAppAttestService failed (e.g. Apple's attestation server unreachable).
    case attestationFailed(String)
    case timeout
    case network(URLError.Code)
    /// Any other non-2xx (400, 402, 403, 404, 413, 502, 503).
    case server(status: Int, code: String, message: String)
    case invalidResponse

    var errorDescription: String? {
        switch self {
        case .quotaExceeded(let q):
            var text = "You've used your \(q.quota) free cloud \(q.noun) this month."
            if let date = q.resetsAt { text += " More on \(MealOSAPIError.resetFormat(date))." }
            return text
        case .rateLimited:
            return "Too many requests to MealOS Cloud. Try again in a minute."
        case .unauthorized:
            return "MealOS Cloud didn't accept this device."
        case .unavailable:
            return "MealOS Cloud isn't available on this device."
        case .attestationFailed:
            return "Couldn't verify this device with Apple. Try again later."
        case .timeout:
            return "MealOS Cloud took too long to answer."
        case .network:
            return "Couldn't reach MealOS Cloud."
        case .server(_, let code, let message):
            switch code {
            case "ai_unavailable", "ai_bad_output": return "MealOS Cloud couldn't read this. Try again."
            case "payload_too_large": return "That's too large to send to MealOS Cloud."
            default: return message.isEmpty ? "MealOS Cloud error (\(code))." : message
            }
        case .invalidResponse:
            return "MealOS Cloud sent an unexpected answer."
        }
    }

    var isQuotaExceeded: Bool {
        if case .quotaExceeded = self { return true }
        return false
    }

    /// Unreachable or slow: worth falling back to on-device instead of failing.
    var isConnectivityProblem: Bool {
        switch self {
        case .timeout, .network, .unavailable, .rateLimited, .attestationFailed: return true
        case .server(let status, _, _): return status >= 500
        default: return false
        }
    }

    /// Resets are midnight UTC; in the device's zone that would read as the day before west of UTC.
    static func resetFormat(_ date: Date) -> String {
        var style = Date.FormatStyle.dateTime.day().month(.wide)
        style.timeZone = TimeZone(identifier: "UTC")!
        return date.formatted(style)
    }
}

/// The `{ "error": …, "message": … }` body of every non-2xx response.
nonisolated struct APIErrorBody: Decodable {
    let error: String
    let message: String?
    let kind: String?
    let plan: String?
    let quota: Int?
    let used: Int?
    let resetsAt: Date?
    let retryAfter: Int?
}

// MARK: - Quota

nonisolated struct QuotaUsage: Decodable, Equatable, Sendable {
    let quota: Int
    let used: Int
    let resetsAt: Date?
}

nonisolated struct QuotaStatus: Decodable, Equatable, Sendable {
    let plan: String
    let month: String
    let recipe: QuotaUsage
    let receipt: QuotaUsage
    let recommend: QuotaUsage
}

// MARK: - Recipe extraction

nonisolated struct RecipeExtractRequest: Encodable, Sendable {
    enum Source: String, Encodable, Sendable { case photo, text, url }

    let source: Source
    var text: String?
    var imageBase64: String?
    var imageMimeType: String?
    var language: String?
    var availableTags: [String]

    /// The Worker's cap for `text`.
    static let maxTextCharacters = 400_000
}

// MARK: - Recommendations

nonisolated struct RecommendRequest: Encodable, Sendable {
    struct Context: Encodable, Sendable {
        let mealType: String
        let timeOverride: Int?
        let vibe: String
        let includedIngredients: String
    }

    struct Preferences: Encodable, Sendable {
        let cookingSkillLevel: String
        let dietaryPreferences: String
        let allergies: [String]
        let dislikedIngredients: [String]
        let favoriteIngredients: [String]
        let favoriteTags: [String]
        let targetDailyCalories: Int?
        let planLeftovers: Bool
        let maxPrepTimeMinutes: Int?
    }

    struct CatalogRecipe: Encodable, Sendable {
        let id: String
        let title: String
        let type: String
        let totalMinutes: Int
        let summary: String
    }

    let context: Context
    let preferences: Preferences
    let upcomingMeals: [String]
    let pastMeals: [String]
    let recipes: [CatalogRecipe]
    /// Household taste from 👍/👎 votes, without names. Omitted when empty.
    var householdHints: [String]? = nil

    static let maxRecipes = 500
}

// MARK: - Receipts

nonisolated struct ReceiptParseRequest: Encodable, Sendable {
    let lines: [String]
    let locale: String?
    let currency: String?
    let language: String?

    static let maxLines = 300
    static let maxLineLength = 300
}

nonisolated struct ReceiptItem: Decodable, Equatable, Sendable {
    enum Area: String, Decodable, Sendable {
        case fridge, freezer, cupboard, spices
    }

    let name: String
    let amount: Double
    /// A `Unit` raw value.
    let unit: String
    let area: Area
    let keepsDays: Int
    /// false = bag, deposit, discount, non-food: show as skipped, don't add to the pantry.
    let isFood: Bool
    let sourceLine: String

    enum CodingKeys: String, CodingKey { case name, amount, unit, area, keepsDays, isFood, sourceLine }

    init(name: String, amount: Double, unit: String, area: Area, keepsDays: Int, isFood: Bool, sourceLine: String) {
        self.name = name
        self.amount = amount
        self.unit = unit
        self.area = area
        self.keepsDays = keepsDays
        self.isFood = isFood
        self.sourceLine = sourceLine
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        amount = try c.decodeIfPresent(Double.self, forKey: .amount) ?? 1
        unit = try c.decodeIfPresent(String.self, forKey: .unit) ?? "piece"
        let rawArea = try c.decodeIfPresent(String.self, forKey: .area) ?? ""
        area = Area(rawValue: rawArea) ?? .cupboard
        keepsDays = try c.decodeIfPresent(Int.self, forKey: .keepsDays) ?? 0
        isFood = try c.decodeIfPresent(Bool.self, forKey: .isFood) ?? true
        sourceLine = try c.decodeIfPresent(String.self, forKey: .sourceLine) ?? ""
    }
}

nonisolated struct ReceiptParseResponse: Decodable, Sendable {
    let items: [ReceiptItem]
}

// MARK: - Attest / admin

nonisolated struct AttestChallenge: Decodable, Sendable {
    let challenge: String
}

nonisolated struct AttestRegisterRequest: Encodable, Sendable {
    let keyId: String
    let attestation: String
    let challenge: String
}

nonisolated struct OKResponse: Decodable, Sendable {
    let ok: Bool
}

nonisolated struct AdminPublishResponse: Decodable, Sendable {
    let id: UUID
    let storekitId: String?
}

// MARK: - JSON

nonisolated enum MealOSAPIJSON {
    /// `resetsAt` comes as `2027-01-01T00:00:00.000Z`; plain `.iso8601` rejects the fraction.
    static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let string = try decoder.singleValueContainer().decode(String.self)
            let fractional = ISO8601DateFormatter()
            fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let date = fractional.date(from: string) ?? ISO8601DateFormatter().date(from: string) {
                return date
            }
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Bad date \(string)"))
        }
        return decoder
    }
}
