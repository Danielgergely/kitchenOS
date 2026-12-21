//
//  HouseholdWidget.swift
//  KitchenOS
//
//  Who is waiting for a favourite (one-tap plan), else last week's 👍/👎.
//

import SwiftUI
import SwiftData

struct HouseholdWidget: View {
    let size: WidgetSize

    @Environment(\.modelContext) private var modelContext
    @Query private var members: [HouseholdMember]
    @Query private var meals: [PlannedMeal]
    @Query private var recipes: [Recipe]
    @Query private var days: [Day]
    @Query private var preferences: [UserPreferences]

    var body: some View {
        let model = FairnessHintModel.make(members: members, meals: meals, recipes: recipes, days: days,
                                           preferences: RecordDeduplicator.canonicalPreferences(preferences))
        BaseWidgetLayout(size: size, color: .pink, icon: "person.3.fill", title: "Household",
                         subtitle: subtitle(model)) {
            if let model {
                VStack(alignment: .leading, spacing: 6) {
                    Text(model.hint.headline())
                        .font(.headline)
                        .lineLimit(3)
                        .minimumScaleFactor(0.8)
                    if let slot = model.slot {
                        Button("Plan \(model.hint.recipeTitle)") {
                            HapticManager.notification(type: .success)
                            withAnimation(.spring()) {
                                MealSlotEditor.assign(recipe: model.recipe, snapshot: DataExchangeService.planSnapshot(model.recipe),
                                                      type: slot.type, date: slot.date, days: days, in: modelContext)
                            }
                        }
                        .font(.subheadline.weight(.semibold))
                        .buttonStyle(.borderless)
                        .lineLimit(1)
                        .accessibilityLabel("Plan \(model.hint.recipeTitle) for \(LeftoverText.slot(slot))")
                    }
                }
            } else {
                Text(weekTotals)
                    .font(.system(.title, design: .rounded, weight: .bold))
                    .minimumScaleFactor(0.5)
                    .lineLimit(1)
                    .accessibilityLabel(weekTotalsSpoken)
            }
        }
    }

    private var lastWeek: (likes: Int, dislikes: Int) {
        let start = Calendar.current.date(byAdding: .day, value: -7, to: Calendar.current.startOfDay(for: Date())) ?? .distantPast
        let values = meals.filter { ($0.day?.date ?? .distantPast) >= start }.flatMap { HouseholdStore.resolvedVotes($0).values }
        return (values.filter { $0 > 0 }.count, values.filter { $0 < 0 }.count)
    }

    private var weekTotals: String {
        let totals = lastWeek
        return "\(totals.likes) 👍  \(totals.dislikes) 👎"
    }

    private var weekTotalsSpoken: String {
        let totals = lastWeek
        return "\(totals.likes) likes, \(totals.dislikes) dislikes in the last 7 days"
    }

    private func subtitle(_ model: FairnessHintModel?) -> String {
        if let model {
            return model.slot.map { "\(model.hint.likesText) · \(LeftoverText.slot($0))" } ?? model.hint.likesText
        }
        return lastWeek == (0, 0) ? "Rate meals in the Week Plan" : "Last 7 days"
    }
}
