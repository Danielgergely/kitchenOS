//
//  MealSlotView.swift
//  KitchenOS
//
//  Created by Daniel Gergely on 2/16/26.
//
import SwiftUI
import SwiftData

struct MealSlotView: View {
    let title: String
    let meal: PlannedMeal?
    let expandUp: Bool

    var onTap: () -> Void
    var onDelete: () -> Void
    var onNotes: () -> Void
    var onCloseEmpty: (() -> Void)? = nil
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

    /// One-day-per-page layout on compact width: a full-width card with an actions menu.
    var isCompact = false

    /// Household members, for the 👍/👎 chips.
    var members: [HouseholdMember] = []
    /// Opens "How was it?"; nil for meals that haven't happened yet.
    var onVote: (() -> Void)? = nil

    @State private var showingRatingPopover = false

    var body: some View {
        if isCompact, let meal {
            compactCard(meal)
                .contextMenu { actions }
                .popover(isPresented: $showingRatingPopover) { RatingPopover(meal: meal) }
        } else {
            columnBody
        }
    }

    private func compactCard(_ meal: PlannedMeal) -> some View {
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
            symbol: cooking.icon,
            tint: cooking.color,
            rating: meal.ratingGiven,
            isCooked: meal.cookedAt != nil,
            imageOpacity: cooking == .leftovers ? 0.4 : 1,
            votes: VoteChips(meal: meal, members: members, showsFaces: true),
            onTap: onTap
        ) { actions }
    }

    private var columnBody: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title.uppercased())
                .font(.caption2.bold())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            
            ZStack(alignment: .topTrailing) {
                
                // 1. THE MAIN CLICKABLE CARD
                ZStack(alignment: .bottomLeading) {
                    // --- BACKGROUND LAYER ---
                    if let meal {
                        if let imageData = meal.recipe?.image ?? leftoverImageData, let uiImage = UIImage(data: imageData) {
                            Image(uiImage: uiImage)
                                .resizable()
                                .scaledToFill()
                                .frame(minWidth: 0, maxWidth: .infinity, minHeight: 80, maxHeight: .infinity)
                                .clipped()
                                .overlay(Color.black.opacity(0.3))
                                .opacity(meal.cookingType == .leftovers ? 0.3 : 1.0)
                        } else {
                            ZStack {
                                let safeCookingType = meal.cookingType ?? .homeCooked
                                RoundedRectangle(cornerRadius: 10)
                                    .fill(safeCookingType == .homeCooked ? Color.blue.opacity(0.1) : safeCookingType.color.opacity(0.2))
                                if safeCookingType != .homeCooked {
                                    Image(systemName: safeCookingType.icon)
                                        .font(.largeTitle.bold())
                                        .foregroundStyle(.white.opacity(0.8))
                                }
                            }
                        }
                    } else {
                        RoundedRectangle(cornerRadius: 10)
                            .fill(Color(uiColor: .secondarySystemBackground))
                    }
                    
                    // --- TEXT LAYER ---
                    if let meal {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(meal.displayTitle)
                                .font(.caption.weight(.bold))
                                .lineLimit(2)
                                .minimumScaleFactor(0.85)
                                .foregroundStyle(hasImage(meal) ? .white : .primary)
                            
                            // Rating
                            if let rating = meal.ratingGiven {
                                HStack(spacing: 2) {
                                    ForEach(0..<rating, id: \.self) { _ in
                                        Image(systemName: "star.fill")
                                            .font(.caption2)
                                            .foregroundStyle(.yellow)
                                    }
                                }
                                .padding(.bottom, 2)
                            }

                            if let onVote {
                                if HouseholdStore.resolvedVotes(meal).isEmpty {
                                    if MealTiming.hasHappened(meal.type, on: meal.day?.date ?? .distantFuture) {
                                        Button(action: onVote) {
                                            Label("Rate", systemImage: "hand.thumbsup")
                                                .font(.caption2.weight(.semibold))
                                                .padding(.horizontal, 8)
                                                .padding(.vertical, 4)
                                                .background(Capsule().fill(hasImage(meal) ? Color.black.opacity(0.35) : Color.green.opacity(0.14)))
                                                .foregroundStyle(hasImage(meal) ? Color.white : Color.green)
                                        }
                                        .buttonStyle(.plain)
                                        .accessibilityLabel("How was it? Rate \(meal.displayTitle)")
                                    }
                                } else {
                                    Button(action: onVote) {
                                        VoteChips(meal: meal, members: members, onImage: hasImage(meal))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            
                            HStack(spacing: 4) {
                                if meal.cookingType == .eatingOut {
                                    Image(systemName: "infinity")
                                } else if let recipe = meal.recipe {
                                    Image(systemName: "clock")
                                    Text("\(recipe.prepTime.totalMinutes)m")
                                    if let people = meal.guestCount {
                                        Image(systemName: "person.fill")
                                        Text("\(people)")
                                    }
                                    if meal.makesExtra {
                                        Text("×2")
                                    }
                                }
                            }
                            .font(.caption2.weight(.medium))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .foregroundStyle(hasImage(meal) ? .white.opacity(0.9) : .secondary)
                        }
                        .padding(8)
                    } else {
                        Image(systemName: "plus")
                            .font(.headline)
                            .foregroundStyle(.tertiary)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                    }
                }
                .frame(minHeight: 80, maxHeight: .infinity)
                .contentShape(Rectangle())
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .onTapGesture { onTap() }
                
                // 2. DELETE (filled slot) or COLLAPSE (expanded-but-empty slot)
                SlotCornerButton(
                    hasMeal: meal != nil,
                    expandUp: expandUp,
                    onDelete: onDelete,
                    onCloseEmpty: onCloseEmpty
                )
            }
        }
        .contextMenu { actions }
        .popover(isPresented: $showingRatingPopover) {
            if let meal = meal {
                RatingPopover(meal: meal)
            }
        }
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

        if isCompact {
            Divider()
            Button(role: .destructive, action: onDelete) {
                Label("Delete", systemImage: "trash")
            }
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

    private func hasImage(_ meal: PlannedMeal) -> Bool {
        return meal.recipe?.image != nil
    }
}

