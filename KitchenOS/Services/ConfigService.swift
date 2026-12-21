//
//  ConfigService.swift
//  KitchenOS
//
//  Created by Daniel Gergely on 3/1/26.
//
import Foundation

/// Values from Config.xcconfig via Info.plist. A missing or empty value comes back
/// empty/nil, and the feature that needs it is hidden or reports an error.
struct Secrets {
    private static func value(_ key: String) -> String? {
        guard let raw = Bundle.main.object(forInfoDictionaryKey: key) as? String else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        // An unset xcconfig variable can arrive as an empty string or as the literal "$(KEY)".
        return trimmed.isEmpty || trimmed.hasPrefix("$(") ? nil : trimmed
    }

    static var googleApiKey: String { value("GOOGLE_API_KEY") ?? "" }

    static var supabaseURL: URL? {
        value("SUPABASE_URL").flatMap { URL(string: "https://\($0)") }
    }

    static var supabasePublishableKey: String? { value("SUPABASE_PUBLISHABLE_KEY") }

    /// nil when not configured, so admin mode can never be unlocked with an empty password.
    static var adminPassword: String? { value("ADMIN_PASSWORD") }
}
