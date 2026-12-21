//
//  Household.swift
//  KitchenOS
//
//  The people who eat from the plan and their 👍/👎 per meal.
//
import Foundation
import SwiftData

// CloudKit-mirrored: every property defaulted or optional, no .unique.
@Model
final class HouseholdMember {
    /// Not unique: "Me" uses a fixed id on every device, so two devices may each insert a twin.
    var id: UUID = UUID()
    var name: String = ""
    var emoji: String = ""
    var colorName: String = MemberColor.blue.rawValue
    var isMe: Bool = false
    var sortOrder: Int = 0
    var createdAt: Date = Date()

    init(id: UUID = UUID(), name: String, emoji: String = "", color: MemberColor = .blue, isMe: Bool = false, sortOrder: Int = 0) {
        self.id = id
        self.name = name
        self.emoji = emoji
        self.colorName = color.rawValue
        self.isMe = isMe
        self.sortOrder = sortOrder
    }

    var color: MemberColor { MemberColor(rawValue: colorName) ?? .blue }

    /// Emoji, else the first letter.
    var badge: String {
        if !emoji.isEmpty { return emoji }
        return name.first.map { String($0).uppercased() } ?? "?"
    }

    static let meID = UUID(uuidString: "00000000-0000-0000-0000-00000000E0E0")!
}

enum MemberColor: String, CaseIterable, Identifiable {
    case blue, green, orange, pink, purple, teal, red, yellow
    var id: String { rawValue }
}

/// One person's verdict on one planned meal. Clearing writes value 0 instead of deleting,
/// so a twin row synced from another device can't bring an old vote back.
@Model
final class MealVote {
    var memberID: UUID?
    /// +1, -1, or 0 (cleared).
    var value: Int = 0
    var createdAt: Date = Date()
    /// Kept so learning survives the recipe link being cleared.
    var recipeID: UUID?
    var meal: PlannedMeal?

    init(memberID: UUID, value: Int, recipeID: UUID?, meal: PlannedMeal?, createdAt: Date = Date()) {
        self.memberID = memberID
        self.value = value
        self.recipeID = recipeID
        self.meal = meal
        self.createdAt = createdAt
    }
}
