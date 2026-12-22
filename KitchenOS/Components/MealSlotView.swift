//
//  MealSlotView.swift
//  KitchenOS
//
//  Created by Daniel Gergely on 2/16/26.
//
import SwiftUI
import SwiftData

struct MealSlotView: View {
    let meal: PlannedMeal?

    var onTap: () -> Void
    var onDelete: () -> Void
    /// Called when the user wants to save this meal's recipe snapshot to their personal library.
    /// `nil` means the meal has no snapshot, or the recipe is already in the library.
    var onSaveToLibrary: (() -> Void)? = nil
    /// True when the recipe is already saved (shows "Owned by Both" badge instead of save button).
    var isAlreadySaved: Bool = false

    /// Deducts the recipe from the pantry; nil when the meal can't be cooked (or already was).
    var onCooked: (() -> Void)? = nil

    var leftoverImageData: Data? = nil

    /// Called after "Make Extra for Tomorrow" is switched on.
    var onMakesExtra: (() -> Void)? = nil

    /// Household members, for the 👍/👎 chips.
    var members: [HouseholdMember] = []
    /// Opens "How was it?"; nil for meals that haven't happened yet.
    var onVote: (() -> Void)? = nil

    /// Opens cook mode from the block itself (tonight's dinner).
    var onCook: (() -> Void)? = nil

    @State private var showingRatingPopover = false

    var body: some View {
        if let meal {
            card(meal)
                .contextMenu { actions }
                .popover(isPresented: $showingRatingPopover) { RatingPopover(meal: meal) }
        }
    }

    private func card(_ meal: PlannedMeal) -> some View {
        let cooking = meal.cookingType ?? .homeCooked
        var meta: [String] = []
        if let recipe = meal.recipe {
            meta.append("\(recipe.prepTime.totalMinutes) min")
            if let people = meal.guestCount { meta.append(people == 1 ? "1 person" : "\(people) people") }
            if meal.makesExtra { meta.append("Makes extra") }
        } else if cooking != .homeCooked {
            meta.append(cooking.rawValue)
        }
        return MealCard(
            slot: meal.type,
            title: meal.displayTitle,
            meta: meta,
            imageData: meal.recipe?.image ?? leftoverImageData,
            symbol: cooking == .homeCooked ? .food(meal.recipe?.type ?? .mainDish) : .system(cooking.icon),
            rating: meal.ratingGiven,
            isCooked: meal.cookedAt != nil,
            isLeftover: cooking == .leftovers,
            votes: VoteChips(meal: meal, members: members, showsFaces: true, onImage: meal.type == .dinner),
            isHero: meal.type == .dinner,
            onCook: onCook,
            onTap: onTap
        ) { actions }
    }

    @ViewBuilder
    private var actions: some View {
        if let onVote {
            Button(action: onVote) {
                Label("How Was It?", systemImage: "hand.thumbsup")
            }
        }

        if let onCooked {
            Button {
                onCooked()
            } label: {
                Label("Cooked", systemImage: "frying.pan")
            }
        } else if meal?.cookedAt != nil {
            Label("Cooked", systemImage: "checkmark")
                .foregroundStyle(.secondary)
        }

        if let meal, meal.recipe != nil, (meal.cookingType ?? .homeCooked) == .homeCooked {
            Picker(selection: peopleBinding(meal)) {
                Text("As in Recipe").tag(0)
                ForEach(1...12, id: \.self) { Text("\($0)").tag($0) }
            } label: {
                Label(meal.guestCount.map { $0 == 1 ? "1 Person" : "\($0) People" } ?? "People",
                      systemImage: "person.2")
            }
            .pickerStyle(.menu)

            Toggle(isOn: makesExtraBinding(meal)) {
                Label("Make Extra for Tomorrow", systemImage: "takeoutbag.and.cup.and.straw")
            }
        }

        if let meal = meal, meal.recipe != nil || meal.cookingType == .eatingOut {
            Button {
                showingRatingPopover = true
            } label: {
                Label("Rate Meal...", systemImage: "star")
            }

            if meal.ratingGiven != nil {
                Button(role: .destructive) {
                    meal.ratingGiven = nil
                } label: {
                    Label("Clear Rating", systemImage: "slash.circle")
                }
            }
        }

        // Save a shared recipe to personal library
        if let save = onSaveToLibrary {
            Divider()
            Button {
                save()
            } label: {
                Label("Save to My Library", systemImage: "square.and.arrow.down")
            }
        } else if isAlreadySaved {
            Divider()
            Label("Owned by Both", systemImage: "person.2.checkmark")
                .foregroundStyle(.secondary)
        }

        Divider()
        Button(role: .destructive, action: onDelete) {
            Label("Delete", systemImage: "trash")
        }
    }

    private func peopleBinding(_ meal: PlannedMeal) -> Binding<Int> {
        Binding(get: { meal.guestCount ?? 0 }, set: { meal.guestCount = $0 > 0 ? $0 : nil })
    }

    private func makesExtraBinding(_ meal: PlannedMeal) -> Binding<Bool> {
        Binding(get: { meal.makesExtra }, set: { value in
            meal.makesExtra = value
            if value { onMakesExtra?() }
        })
    }

}

