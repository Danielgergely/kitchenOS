//
//  SharedMealEditSheet.swift
//  KitchenOS
//
//  Edits one meal of the shared (household) plan. Only changed fields are sent,
//  so a simultaneous edit by the other person to other fields is kept.
//

import SwiftUI

struct SharedMealEditSheet: View {
    let entry: SharedMealEntry
    let onSave: (SharedMealEdit) -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var date: Date
    @State private var mealType: MealType
    @State private var notes: String
    @State private var guestCount: Int
    @State private var recipeChange: SharedMealEdit.RecipeChange?
    @State private var isPickingRecipe = false

    init(entry: SharedMealEntry, onSave: @escaping (SharedMealEdit) -> Void) {
        self.entry = entry
        self.onSave = onSave
        _date = State(initialValue: entry.date)
        _mealType = State(initialValue: entry.mealType)
        _notes = State(initialValue: entry.notes)
        _guestCount = State(initialValue: entry.guestCount ?? 0)
    }

    private var recipeTitle: String {
        if let recipeChange { return recipeChange.title ?? "Custom meal" }
        return entry.recipeTitle ?? "Custom meal"
    }

    private var edit: SharedMealEdit {
        var edit = SharedMealEdit()
        if !Calendar.current.isDate(date, inSameDayAs: entry.date) { edit.date = date }
        if mealType != entry.mealType { edit.mealType = mealType }
        if notes != entry.notes { edit.notes = notes }
        if guestCount != (entry.guestCount ?? 0) { edit.guestCount = guestCount }
        edit.recipe = recipeChange
        return edit
    }

    var body: some View {
        NavigationStack {
            ThemedForm {
                Section("Meal") {
                    Button {
                        isPickingRecipe = true
                    } label: {
                        LabeledContent("Recipe") {
                            Text(recipeTitle).lineLimit(1)
                        }
                    }
                    .tint(.primary)

                    DatePicker("Day", selection: $date, displayedComponents: .date)

                    Picker("Meal", selection: $mealType) {
                        ForEach(MealType.allCases, id: \.self) { type in
                            Text(type.rawValue).tag(type)
                        }
                    }
                }

                Section("Guests") {
                    Stepper(value: $guestCount, in: 0...30) {
                        LabeledContent("People", value: guestCount == 0 ? "Not set" : "\(guestCount)")
                    }
                }

                Section("Notes") {
                    TextField("Notes", text: $notes, axis: .vertical)
                        .lineLimit(3...8)
                }
            }
            .navigationTitle("Edit Meal")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        onSave(edit)
                        dismiss()
                    }
                    .disabled(edit.isEmpty)
                }
            }
            .sheet(isPresented: $isPickingRecipe) {
                RecipePickerSheet(
                    onSelectRecipe: { recipe in
                        recipeChange = .init(title: recipe.title,
                                             recipeData: DataExchangeService.snapshotRecipe(recipe))
                    },
                    onSelectCustomMeal: { title, cookingType in
                        recipeChange = .init(title: title.isEmpty ? cookingType.rawValue : title,
                                             recipeData: nil)
                    }
                )
            }
        }
    }
}
