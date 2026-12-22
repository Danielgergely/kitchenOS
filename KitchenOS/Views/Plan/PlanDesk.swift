//
//  PlanDesk.swift
//  KitchenOS
//
//  Everything a planned meal can open (recipe, picker, vote, cook mode, toast), shared by Today and Plan.
//

import SwiftUI
import SwiftData

enum PlanSource: String {
    case mine, shared

    static let storageKey = "weekPlan.planSource"
}

@Observable
final class PlanDesk {
    struct SlotTarget: Identifiable {
        let type: MealType
        let date: Date
        let isShared: Bool
        var id: String { "\(type.rawValue)-\(date.timeIntervalSinceReferenceDate)-\(isShared)" }
    }

    var recipe: Recipe?
    var cooking: Recipe?
    var vote: PlannedMeal?
    var slot: SlotTarget?
    var sharedEdit: SharedMealEntry?
    var sharedVote: SharedMealEntry?
    private(set) var cookedMessage: String?
    private var toastTask: Task<Void, Never>?

    func markCooked(_ meal: PlannedMeal, in context: ModelContext) {
        let pantry = PantryService.shared
        guard let record = pantry.cook(meal, in: context) else { return }
        pantry.rescheduleExpiryReminders(in: context)
        HapticManager.notification(type: .success)
        withAnimation(.spring()) {
            cookedMessage = record.summary ?? "Marked as cooked. Nothing was in the pantry."
        }
        toastTask?.cancel()
        toastTask = Task {
            try? await Task.sleep(for: .seconds(6))
            guard !Task.isCancelled else { return }
            dismissToast()
        }
    }

    func undoCook(in context: ModelContext) {
        PantryService.shared.undoCook(in: context)
        dismissToast()
    }

    private func dismissToast() {
        toastTask?.cancel()
        withAnimation(.spring()) { cookedMessage = nil }
        PantryService.shared.clearUndo()
    }
}

struct PlanDeskHost: ViewModifier {
    @Bindable var desk: PlanDesk

    @Environment(\.modelContext) private var modelContext
    @Environment(SharedPlanService.self) private var sharedPlan
    @Query private var days: [Day]

    private var isOwner: Bool { CloudKitSharingCoordinator.shared.ownsSharedPlan }

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottom) {
                if let message = desk.cookedMessage {
                    CookedToast(message: message) { desk.undoCook(in: modelContext) }
                        .padding(.bottom, 16)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .sheet(item: $desk.recipe) { recipe in
                NavigationStack {
                    RecipeDetailView(recipe: recipe, showsClose: true)
                }
            }
            .fullScreenCover(item: $desk.cooking) { CookModeView(recipe: $0) }
            .sheet(item: $desk.vote) { MealVoteSheet(meal: $0) }
            .sheet(item: $desk.slot) { target in
                RecipePickerSheet(
                    onSelectRecipe: { assign($0, to: target) },
                    onSelectCustomMeal: { assign(title: $0, cookingType: $1, to: target) }
                )
                .presentationDetents([.medium, .large])
            }
            .sheet(item: $desk.sharedVote) { SharedMealVoteSheet(entryID: $0.id, isOwner: isOwner) }
            .sheet(item: $desk.sharedEdit) { entry in
                SharedMealEditSheet(entry: entry) { edit in
                    Task { await sharedPlan.updateMeal(id: entry.id, edit: edit, isOwner: isOwner) }
                }
            }
    }

    private func assign(_ recipe: Recipe, to target: PlanDesk.SlotTarget) {
        if target.isShared {
            let snapshot = DataExchangeService.snapshotRecipe(recipe)
            Task { await sharedPlan.addMeal(date: target.date, mealType: target.type, title: recipe.title, notes: "", recipeData: snapshot, isOwner: isOwner) }
        } else {
            MealSlotEditor.assign(recipe: recipe, snapshot: DataExchangeService.planSnapshot(recipe), type: target.type,
                                  date: target.date, days: days, in: modelContext)
        }
    }

    private func assign(title: String, cookingType: CookingType, to target: PlanDesk.SlotTarget) {
        if target.isShared {
            let shown = title.isEmpty ? cookingType.rawValue : title
            Task { await sharedPlan.addMeal(date: target.date, mealType: target.type, title: shown, notes: "", recipeData: nil, isOwner: isOwner) }
        } else {
            MealSlotEditor.assignCustom(title: title, cookingType: cookingType, type: target.type, date: target.date, days: days,
                                        in: modelContext)
        }
    }
}

extension View {
    func planDesk(_ desk: PlanDesk) -> some View { modifier(PlanDeskHost(desk: desk)) }
}

private struct CookedToast: View {
    let message: String
    let onUndo: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.green)
            Text(message).font(.block(.subheadline, .semibold)).lineLimit(2)
            Button("Undo", action: onUndo)
                .font(.block(.subheadline))
                .foregroundStyle(Theme.green)
                .frame(minHeight: 44)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 20)
        .padding(.vertical, 4)
        .background(Theme.onBright, in: Capsule())
        .overlay(Capsule().strokeBorder(.white.opacity(0.12)))
        .padding(.horizontal)
    }
}
