//
//  MealPlannerSheet.swift
//  KitchenOS
//
//  Created by Daniel Gergely on 3/7/26.
//

import SwiftUI
import SwiftData

struct MealPlannerSheet: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(SharedPlanService.self) private var sharedPlan

    private let coordinator = CloudKitSharingCoordinator.shared

    @Query private var allDays: [Day]

    let recipe: Recipe

    @State private var selectedDate: Date
    @State private var selectedMealType: MealType = .dinner
    @State private var planSource: PlanSource

    init(recipe: Recipe, initialDate: Date? = nil) {
        self.recipe = recipe
        _selectedDate = State(initialValue: initialDate ?? Date())
        // Default the toggle to the view the user last had active in the week plan.
        let savedRaw = UserDefaults.standard.string(forKey: PlanSource.storageKey) ?? PlanSource.mine.rawValue
        _planSource = State(initialValue: PlanSource(rawValue: savedRaw) ?? .mine)
    }

    private var isSharedPlanOwner: Bool { coordinator.ownsSharedPlan }
    private var isInSharedPlan: Bool { coordinator.isInSharedPlan }

    var body: some View {
        NavigationStack {
            ThemedForm {
                // Only offer the destination toggle when a shared plan exists.
                if isInSharedPlan {
                    Section {
                        Picker("Plan", selection: $planSource) {
                            Text("My Plan").tag(PlanSource.mine)
                            Text("Shared").tag(PlanSource.shared)
                        }
                        .pickerStyle(.segmented)
                    } header: {
                        Text("Add To")
                    }
                }

                Section {
                    MiniWeekPlannerView(selectedDate: $selectedDate, allDays: allDays)
                        .padding(.vertical, 8)
                } header: {
                    Text("Select Date")
                }

                Section {
                    Picker("Meal Slot", selection: $selectedMealType) {
                        ForEach(MealType.allCases, id: \.self) { type in
                            Text(type.rawValue.capitalized).tag(type)
                        }
                    }
                    .pickerStyle(.segmented)
                } header: {
                    Text("Select Meal")
                }
                
                // Current-slot preview only applies to the private plan (shared data isn't
                // loaded here). For the shared plan we add a new entry rather than replace.
                if planSource == .mine {
                    Section("Current Plan") {
                        if let existingMeal = mealForSelectedSlot {
                            HStack {
                                Image(systemName: existingMeal.cookingType == .eatingOut ? "takeoutbag.and.cup.and.straw" : "fork.knife")
                                    .foregroundStyle(.secondary)
                                Text(existingMeal.displayTitle)
                                    .foregroundStyle(.primary)
                                Spacer()
                                Text("Will be replaced")
                                    .font(.caption)
                                    .foregroundStyle(Theme.warning)
                            }
                        } else {
                            Text("Free").foregroundStyle(Theme.muted)
                        }
                    }
                }
            }
            .navigationTitle("Plan Meal")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add to Plan") {
                        savePlan()
                    }
                }
            }
        }
    }
    
    // Helper to find what is currently planned for the selected date and meal type
    private var mealForSelectedSlot: PlannedMeal? {
        let day = RecordDeduplicator.canonicalDay(in: allDays, for: selectedDate)
        return day?.meal(for: selectedMealType)
    }
    
    private func savePlan() {
        // Shared plan → write to CloudKit shared zone instead of SwiftData.
        if planSource == .shared && isInSharedPlan {
            let owner = isSharedPlanOwner
            let date = selectedDate
            let type = selectedMealType
            let title = recipe.title
            let snapshot = DataExchangeService.snapshotRecipe(recipe)
            Task { await sharedPlan.addMeal(date: date, mealType: type, title: title, notes: "", recipeData: snapshot, isOwner: owner) }
            dismiss()
            return
        }

        savePrivatePlan(snapshot: DataExchangeService.planSnapshot(recipe))
        dismiss()
    }

    private func savePrivatePlan(snapshot: Data?) {
        MealSlotEditor.assign(recipe: recipe, snapshot: snapshot, type: selectedMealType, date: selectedDate,
                              days: allDays, in: modelContext)
    }
}

// MARK: - Mini Week View Component
struct MiniWeekPlannerView: View {
    @Binding var selectedDate: Date
    let allDays: [Day]
    
    @State private var weekOffset: Int = 0
    
    // Calculates the dates for the currently displayed week
    var weekDates: [Date] {
        let baseDate = Calendar.current.date(byAdding: .weekOfYear, value: weekOffset, to: Date()) ?? Date()
        return baseDate.weekDays
    }
    
    var body: some View {
        VStack(spacing: 16) {
            // Header for Navigation
            HStack {
                Button {
                    withAnimation { weekOffset -= 1 }
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.body.weight(.heavy))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.tint)
                
                Spacer()
                
                if let firstDate = weekDates.first {
                    Text(firstDate.formatted("MMMM yyyy"))
                        .font(.headline)
                }
                
                Spacer()
                
                Button {
                    withAnimation { weekOffset += 1 }
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.body.weight(.heavy))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.tint)
            }
            .padding(.horizontal, 8)
            
            // Days Row
            HStack(spacing: 0) {
                ForEach(weekDates, id: \.self) { date in
                    let isSelected = Calendar.current.isDate(date, inSameDayAs: selectedDate)
                    let dayPlan = RecordDeduplicator.canonicalDay(in: allDays, for: date)
                    
                    VStack(spacing: 6) {
                        Text(date.formatted("EEE").prefix(1))
                            .font(.block(.caption, .bold))
                            .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                        
                        Text(date.formatted("d"))
                            .font(.subheadline)
                            .fontWeight(.heavy)
                            .foregroundStyle(isSelected ? Theme.ground : Theme.ink)
                            .frame(width: 40, height: 40)
                            .background(isSelected ? Color.accentColor : Color.clear)
                            .clipShape(Circle())
                        
                        // Indicators for Breakfast, Lunch, Dinner
                        HStack(spacing: 3) {
                            Circle()
                                .fill(dayPlan?.meal(for: .breakfast) != nil ? Theme.yellow : Color.clear)
                                .frame(width: 7, height: 7)
                            Circle()
                                .fill(dayPlan?.meal(for: .lunch) != nil ? Theme.green : Color.clear)
                                .frame(width: 7, height: 7)
                            Circle()
                                .fill(dayPlan?.meal(for: .dinner) != nil ? Theme.aubergine : Color.clear)
                                .frame(width: 7, height: 7)
                            Circle()
                                .fill(dayPlan?.meal(for: .snack) != nil ? Theme.orange : Color.clear)
                                .frame(width: 7, height: 7)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        withAnimation {
                            selectedDate = date
                        }
                    }
                }
            }
            // Legend Row
            HStack(spacing: 16) {
                LegendIndicator(color: Theme.yellow, label: "Breakfast")
                LegendIndicator(color: Theme.green, label: "Lunch")
                LegendIndicator(color: Theme.aubergine, label: "Dinner")
                LegendIndicator(color: Theme.orange, label: "Snack")
            }
            .padding(.top, 4)
        }
    }
}

struct LegendIndicator: View {
    let color: Color
    let label: String
    
    var body: some View {
        HStack(spacing: 4) {
            Circle()
                .fill(color)
                .frame(width: 9, height: 9)
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }
}
