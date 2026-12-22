//
//  DayMeals.swift
//  KitchenOS
//
//  The four meal blocks of one day, from the own plan or the shared one.
//

import SwiftUI
import SwiftData

/// Lays the blocks out in one column, or side by side where there's room.
private struct BlockStack<Content: View>: View {
    let isWide: Bool
    @ViewBuilder let content: () -> Content

    var body: some View {
        if isWide {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 400), spacing: 12, alignment: .top)], alignment: .leading, spacing: 12, content: content)
        } else {
            VStack(spacing: 10, content: content)
        }
    }
}

struct DayMeals: View {
    let date: Date
    let desk: PlanDesk
    let isShared: Bool
    var isWide = false

    @Environment(SharedPlanService.self) private var sharedPlan

    var body: some View {
        if isShared {
            SharedDayMeals(date: date, meals: sharedPlan.meals.filter { Calendar.current.isDate($0.date, inSameDayAs: date) },
                           desk: desk, isWide: isWide)
        } else {
            MyDayMeals(date: date, desk: desk, isWide: isWide)
        }
    }
}

// MARK: - My plan (SwiftData)

struct MyDayMeals: View {
    let date: Date
    let desk: PlanDesk
    var isWide = false

    @Environment(\.modelContext) private var modelContext
    @Query private var days: [Day]
    @Query private var allRecipes: [Recipe]
    @Query private var members: [HouseholdMember]
    @State private var mealPendingDelete: PlannedMeal?

    private func plan(for date: Date) -> Day? { RecordDeduplicator.canonicalDay(in: days, for: date) }

    var body: some View {
        let plan = plan(for: date)
        BlockStack(isWide: isWide) {
            ForEach(MealType.allCases, id: \.self) { type in
                if let meal = plan?.meal(for: type) {
                    VStack(spacing: 8) {
                        slot(type, meal: meal)
                        if MealTiming.hasHappened(type, on: date), HouseholdStore.resolvedVotes(meal).isEmpty {
                            HowWasItRow { desk.vote = meal }
                        }
                    }
                } else {
                    EmptySlotCard(slot: type) { pick(type) }
                }
            }
        }
        .confirmationDialog(
            "Remove \(mealPendingDelete?.displayTitle ?? "meal") from the plan?",
            isPresented: Binding(get: { mealPendingDelete != nil }, set: { if !$0 { mealPendingDelete = nil } }),
            titleVisibility: .visible
        ) {
            Button("Remove", role: .destructive) {
                guard let meal = mealPendingDelete else { return }
                PantryService.shared.mealWillBeDeleted(meal)
                withAnimation(.spring()) { modelContext.delete(meal) }
            }
        }
    }

    private func pick(_ type: MealType) {
        desk.slot = .init(type: type, date: date, isShared: false)
    }

    private func slot(_ type: MealType, meal: PlannedMeal) -> some View {
        let saved = isAlreadySaved(meal)
        return MealSlotView(
            meal: meal,
            onTap: { if let recipe = meal.recipe { desk.recipe = recipe } else { pick(type) } },
            onDelete: { mealPendingDelete = meal },
            onSaveToLibrary: meal.sharedRecipeData != nil && !saved ? { saveToLibrary(meal) } : nil,
            isAlreadySaved: saved,
            onCooked: PantryService.shared.canCook(meal) ? { desk.markCooked(meal, in: modelContext) } : nil,
            leftoverImageData: PlanLookup.leftoverImage(for: meal, on: date, days: days),
            onMakesExtra: { planLeftoversTomorrow(after: type) },
            members: members,
            onVote: MealTiming.isVotable(on: date) ? { desk.vote = meal } : nil,
            onCook: type == .dinner && Calendar.current.isDateInToday(date) && meal.cookedAt == nil ? meal.recipe.map { recipe in { desk.cooking = recipe } } : nil
        )
    }

    // MARK: Save to library

    /// Copies the recipe snapshot of a shared-plan meal into the user's own library, once.
    private func saveToLibrary(_ meal: PlannedMeal) {
        guard let transfer = TransferRecipe.decode(from: meal.sharedRecipeData), !hasLocalCopy(of: transfer) else { return }
        modelContext.insert(transfer.makeRecipe())
    }

    private func isAlreadySaved(_ meal: PlannedMeal) -> Bool {
        guard let transfer = TransferRecipe.decode(from: meal.sharedRecipeData) else { return false }
        return hasLocalCopy(of: transfer)
    }

    private func hasLocalCopy(of transfer: TransferRecipe) -> Bool {
        allRecipes.contains { $0.sourceRecipeId == transfer.id || $0.id == transfer.id }
    }

    /// Fills tomorrow's lunch with "Leftovers" when it's free (dinner leftovers become lunch).
    private func planLeftoversTomorrow(after type: MealType) {
        guard let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: date) else { return }
        let slot: MealType = type == .dinner ? .lunch : type
        let day: Day
        if let existing = plan(for: tomorrow) {
            guard existing.meal(for: slot) == nil else { return }
            day = existing
        } else {
            day = Day(date: Calendar.current.startOfDay(for: tomorrow))
            modelContext.insert(day)
        }
        let meal = PlannedMeal(type: slot, day: day, title: CookingType.leftovers.rawValue, cookingType: .leftovers)
        day.plannedMeals?.append(meal)
    }
}

enum PlanLookup {
    /// Leftovers borrow the photo of yesterday's dinner, else lunch.
    static func leftoverImage(for meal: PlannedMeal, on date: Date, days: [Day]) -> Data? {
        guard meal.cookingType == .leftovers,
              let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: date),
              let plan = RecordDeduplicator.canonicalDay(in: days, for: yesterday) else { return nil }
        return plan.meal(for: .dinner)?.recipe?.image ?? plan.meal(for: .lunch)?.recipe?.image
    }
}

// MARK: - Shared plan (CloudKit shared zone)

struct SharedDayMeals: View {
    let date: Date
    let meals: [SharedMealEntry]
    let desk: PlanDesk
    var isWide = false

    @Environment(SharedPlanService.self) private var sharedPlan
    @Query private var allRecipes: [Recipe]

    var body: some View {
        BlockStack(isWide: isWide) {
            ForEach(MealType.allCases, id: \.self) { type in
                if let meal = meals.first(where: { $0.mealType == type }) {
                    MealCard(
                        slot: type,
                        title: meal.recipeTitle ?? type.rawValue,
                        meta: meta(meal),
                        imageData: meal.imageData,
                        sharedVotes: SharedVoteChips(votes: meal.votes, onImage: type == .dinner),
                        isHero: type == .dinner,
                        onTap: { SharedRecipeOpener.open(meal, desk: desk, library: allRecipes) }
                    ) {
                        if MealTiming.isVotable(on: date) {
                            Button("How Was It?", systemImage: "hand.thumbsup") { desk.sharedVote = meal }
                        }
                        Button("Edit", systemImage: "pencil") { desk.sharedEdit = meal }
                        Button("Delete", systemImage: "trash", role: .destructive) {
                            Task { await sharedPlan.deleteMeal(id: meal.id, isOwner: CloudKitSharingCoordinator.shared.ownsSharedPlan) }
                        }
                    }
                } else {
                    EmptySlotCard(slot: type) { desk.slot = .init(type: type, date: date, isShared: true) }
                }
            }
        }
    }

    private func meta(_ meal: SharedMealEntry) -> [String] {
        [meal.guestCount.map { $0 == 1 ? "1 person" : "\($0) people" }, meal.notes.isEmpty ? nil : meal.notes].compactMap { $0 }
    }
}

enum SharedRecipeOpener {
    /// Prefers the local copy (editing and cook mode work); otherwise a transient, read-only recipe from the snapshot.
    /// Custom meals have no recipe, so they open for editing.
    static func open(_ entry: SharedMealEntry, desk: PlanDesk, library: [Recipe]) {
        guard let transfer = TransferRecipe.decode(from: entry.sharedRecipeData) else {
            desk.sharedEdit = entry
            return
        }
        if let local = library.first(where: { $0.id == transfer.id || $0.sourceRecipeId == transfer.id }) {
            desk.recipe = local
            return
        }
        // Shared snapshots carry no photo, only the meal's thumbnail.
        let recipe = transfer.makeRecipe()
        if recipe.image == nil { recipe.image = entry.imageData }
        desk.recipe = recipe
    }
}
