//
//  PantryItem.swift
//  KitchenOS
//
import Foundation
import SwiftData

enum PantryArea: String, Codable, CaseIterable, Identifiable {
    // Raw values match the Worker's receipt `area`.
    case fridge, freezer, cupboard, spices

    var id: String { rawValue }

    var title: String {
        switch self {
        case .fridge: return "Fridge"
        case .freezer: return "Freezer"
        case .cupboard: return "Cupboard"
        case .spices: return "Spices"
        }
    }

    var icon: String {
        switch self {
        case .fridge: return "refrigerator"
        case .freezer: return "snowflake"
        case .cupboard: return "cabinet"
        case .spices: return "leaf"
        }
    }
}

enum PantrySource: String, Codable, CaseIterable {
    case receipt, manual, shopping
}

// CloudKit-mirrored: every property defaulted or optional, enums stored as raw strings.
@Model
final class PantryItem {
    var id: UUID = UUID()
    var name: String = ""
    /// `IngredientNormalizer.canonicalKey(name)`, for matching recipes and the shopping list.
    var normalizedName: String = ""
    var amount: Double = 0
    var unitRaw: String = Unit.piece.rawValue
    var areaRaw: String = PantryArea.cupboard.rawValue
    var categoryRaw: String?
    var useBy: Date?
    /// Salt, oil, flour…: never deducted, always counts as "at home" unless `isOut`.
    var isStaple: Bool = false
    /// A staple that ran out; it stays in the pantry so it's remembered as a staple.
    var isOut: Bool = false
    var addedAt: Date = Date()
    var sourceRaw: String = PantrySource.manual.rawValue

    init(name: String, amount: Double, unit: Unit, area: PantryArea, category: Category? = nil,
         useBy: Date? = nil, isStaple: Bool = false, addedAt: Date = Date(), source: PantrySource = .manual) {
        self.name = name
        self.normalizedName = IngredientNormalizer.canonicalKey(name)
        self.amount = amount
        self.unitRaw = unit.rawValue
        self.areaRaw = area.rawValue
        self.categoryRaw = category?.rawValue
        self.useBy = useBy
        self.isStaple = isStaple
        self.addedAt = addedAt
        self.sourceRaw = source.rawValue
    }

    var unit: Unit {
        get { Unit(rawValue: unitRaw) ?? .piece }
        set { unitRaw = newValue.rawValue }
    }

    var area: PantryArea {
        get { PantryArea(rawValue: areaRaw) ?? .cupboard }
        set { areaRaw = newValue.rawValue }
    }

    var category: Category? {
        get { categoryRaw.flatMap(Category.init(rawValue:)) }
        set { categoryRaw = newValue?.rawValue }
    }

    var source: PantrySource {
        get { PantrySource(rawValue: sourceRaw) ?? .manual }
        set { sourceRaw = newValue.rawValue }
    }

    /// Renames and keeps the matching key in step.
    func rename(_ newName: String) {
        name = newName
        normalizedName = IngredientNormalizer.canonicalKey(newName)
    }
}
