//
//  Day.swift
//  KitchenOS
//
//  Created by Daniel Gergely on 2/16/26.
//
import Foundation
import SwiftData

@Model
final class Day {
    var date: Date = Date()
    var note: String?
    
    @Relationship(deleteRule: .cascade, inverse: \PlannedMeal.day)
    var plannedMeals: [PlannedMeal]? = []
    
    init(date: Date, note: String? = nil) {
        self.date = date
        self.note = note
    }
    
    func meal(for type: MealType) -> PlannedMeal? {
        // Merged duplicates can leave two meals in one slot; pick the same one on every device.
        plannedMeals?.filter { $0.type == type }
            .min { RecordDeduplicator.mealSignature($0) < RecordDeduplicator.mealSignature($1) }
    }
}
