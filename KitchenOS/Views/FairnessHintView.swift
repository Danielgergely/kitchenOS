//
//  FairnessHintView.swift
//  KitchenOS
//
//  "Mia hasn't had a favourite since Monday · Plan Pasta al limone (Mia 👍 twice)",
//  planned into the next free slot in one tap. Today and Plan.
//

import SwiftUI
import SwiftData

/// Everything the hint needs, read from SwiftData once per render.
struct FairnessHintModel {
    var hint: FairnessHint
    var member: HouseholdMember?
    var recipe: Recipe
    var slot: LeftoverSuggester.Slot?

    static func make(members: [HouseholdMember], meals: [PlannedMeal], recipes: [Recipe], days: [Day],
                     preferences: UserPreferences?) -> FairnessHintModel? {
        let taste = HouseholdStore.taste(members: members, meals: meals)
        guard let hint = HouseholdStore.fairnessHint(taste: taste, meals: meals, recipes: recipes, preferences: preferences),
              let recipe = recipes.first(where: { $0.id == hint.recipeID }) else { return nil }
        return FairnessHintModel(hint: hint, member: HouseholdStore.roster(members).first { $0.id == hint.memberID },
                                 recipe: recipe, slot: HouseholdStore.freeSlot(days: days))
    }
}

struct FairnessHintView: View {
    let onPlan: (Recipe, LeftoverSuggester.Slot) -> Void

    @Query private var members: [HouseholdMember]
    @Query private var meals: [PlannedMeal]
    @Query private var recipes: [Recipe]
    @Query private var days: [Day]
    @Query private var preferences: [UserPreferences]

    var body: some View {
        if let model = FairnessHintModel.make(members: members, meals: meals, recipes: recipes, days: days,
                                              preferences: RecordDeduplicator.canonicalPreferences(preferences)) {
            FairnessHintContent(model: model, onPlan: onPlan)
                .foregroundStyle(Theme.ink)
                .cardBlock(padding: 16)
        }
    }
}

struct FairnessHintContent: View {
    let model: FairnessHintModel
    let onPlan: (Recipe, LeftoverSuggester.Slot) -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            if let member = model.member { MemberBadge(member: member, size: 36) }
            VStack(alignment: .leading, spacing: 2) {
                Text(model.hint.headline())
                    .font(.block(.subheadline))
                    .fixedSize(horizontal: false, vertical: true)
                Text(detail)
                    .font(.block(.footnote, .semibold))
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            if let slot = model.slot {
                Button("Plan") {
                    HapticManager.notification(type: .success)
                    onPlan(model.recipe, slot)
                }
                .buttonStyle(PlanPillStyle())
                .accessibilityLabel("Plan \(model.hint.recipeTitle) for \(LeftoverText.slot(slot))")
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var detail: String {
        let base = "\(model.hint.recipeTitle) (\(model.hint.likesText))"
        guard let slot = model.slot else { return base + " · no free slot this week" }
        return base + " · \(LeftoverText.slot(slot))"
    }
}
