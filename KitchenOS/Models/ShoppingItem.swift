//
//  ShoppingItem.swift
//  KitchenOS
//
//  Created by Daniel Gergely on 3/2/26.
//
import Foundation
import SwiftData

@Model
class ShoppingItem {
    var name: String = ""
    var amount: Double = 1.0
    var unit: Unit = Unit.piece
    var isChecked: Bool = false
    var createdAt: Date = Date()
    var reminderId: String? = nil
    /// Generated from the week plan; rebuilding replaces these, manual items stay.
    var fromPlan: Bool = false
    /// The pantry already holds all of it ("Already at home").
    var coveredByPantry: Bool = false
    /// When checking it off put it into the pantry; cleared again on uncheck.
    var pantryAddedAt: Date?

    init(name: String, amount: Double, unit: Unit) {
        self.name = name
        self.amount = amount
        self.unit = unit
    }
}
