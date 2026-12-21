//
//  LeftoversPanel.swift
//  KitchenOS
//
//  Week Plan section: predicted pack remainders for the next 7 days and library
//  recipes that use them up, planned in one tap.
//

import SwiftUI
import SwiftData

struct LeftoversPanel: View {
    let start: Date
    /// Compact width: a rounded card inside a page instead of a full-width bar.
    var isCard = false
    let onPlan: (Recipe, LeftoverSuggester.Slot) -> Void

    @Query private var meals: [PlannedMeal]
    @Query private var pantry: [PantryItem]
    @Query private var recipes: [Recipe]
    @Query private var preferences: [UserPreferences]
    @Query private var members: [HouseholdMember]

    @AppStorage("weekPlan.leftoversExpanded") private var isExpanded = true
    @State private var packSizeKey: PackSizeTarget?
    /// Bumped when a pack size changes; overrides live in UserDefaults, which SwiftUI doesn't observe.
    @State private var packSizeVersion = 0
    @State private var listHeight: CGFloat = 0

    var body: some View {
        let report = makeReport()
        if !report.leftovers.isEmpty || report.result.score != nil {
            VStack(alignment: .leading, spacing: 8) {
                header(report)
                if isExpanded {
                    // The list is as tall as its rows up to a cap; a bare ScrollView would take the cap.
                    ScrollView {
                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(report.leftovers) { leftover in
                                row(leftover, suggestions: report.suggestions(for: leftover))
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { listHeight = $0 }
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .frame(height: listHeight > 0 ? min(listHeight, 220) : nil)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, isCard ? 12 : 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                if isCard {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(Color(uiColor: .secondarySystemGroupedBackground))
                } else {
                    Rectangle().fill(.bar)
                }
            }
            .sheet(item: $packSizeKey) { target in
                PackSizeSheet(target: target) { packSizeVersion += 1 }
            }
        }
    }

    private func makeReport() -> LeftoverReport {
        _ = packSizeVersion
        return LeftoverReport.build(start: start, meals: meals, pantry: pantry, recipes: recipes,
                                    preferences: preferences.first,
                                    household: HouseholdStore.taste(members: members, meals: meals))
    }

    private func header(_ report: LeftoverReport) -> some View {
        Button {
            withAnimation(.snappy) { isExpanded.toggle() }
        } label: {
            HStack {
                Label(report.leftovers.isEmpty ? "Nothing left over" : "Leftovers", systemImage: "takeoutbag.and.cup.and.straw")
                    .font(.subheadline.weight(.semibold))
                if !report.leftovers.isEmpty {
                    Text("\(report.leftovers.count)")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if let score = report.result.score {
                    Text("Score \(score)")
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                if !report.leftovers.isEmpty {
                    Image(systemName: "chevron.down")
                        .rotationEffect(.degrees(isExpanded ? 0 : -90))
                        .foregroundStyle(.secondary)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(report.leftovers.isEmpty)
    }

    private func row(_ leftover: LeftoverPlanner.Leftover, suggestions: [LeftoverSuggester.Suggestion]) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(LeftoverText.line(leftover))
                    .font(.subheadline)
                ForEach(suggestions) { suggestion in
                    HStack(spacing: 8) {
                        Text("\(suggestion.title) · \(LeftoverText.slot(suggestion.slot))")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Button("Plan") {
                            guard let recipe = recipes.first(where: { $0.id == suggestion.recipeID }) else { return }
                            HapticManager.notification(type: .success)
                            onPlan(recipe, suggestion.slot)
                        }
                        .font(.footnote.weight(.semibold))
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Plan \(suggestion.title) for \(LeftoverText.slot(suggestion.slot))")
                    }
                }
            }
            Spacer(minLength: 0)
            Menu {
                Button("Pack Size…", systemImage: "shippingbox") {
                    packSizeKey = PackSizeTarget(key: leftover.key, name: leftover.name)
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .foregroundStyle(.secondary)
            }
            .accessibilityLabel("More for \(leftover.name)")
        }
    }
}

struct PackSizeTarget: Identifiable {
    let key: String
    let name: String
    var id: String { key }
}

/// Sets the pack size the user actually buys for one ingredient.
struct PackSizeSheet: View {
    let target: PackSizeTarget
    let onChange: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var amount: Double = 0
    @State private var unit: Unit = .g

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        TextField("Amount", value: $amount, format: .number)
                            .keyboardType(.decimalPad)
                        Picker("Unit", selection: $unit) {
                            ForEach(Unit.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                        }
                        .labelsHidden()
                    }
                } header: {
                    Text("Pack Size")
                } footer: {
                    if let builtIn = PackSizes.builtIn(forKey: target.key) {
                        Text("Default: \(builtIn.description)")
                    }
                }
                if PackSizes.override(forKey: target.key) != nil {
                    Section {
                        Button("Use Default", role: .destructive) {
                            PackSizes.setOverride(nil, forKey: target.key)
                            onChange()
                            dismiss()
                        }
                    }
                }
            }
            .navigationTitle(target.name.capitalized)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        PackSizes.setOverride((amount, unit), forKey: target.key)
                        onChange()
                        dismiss()
                    }
                    .disabled(amount <= 0)
                }
            }
            .onAppear {
                if let pack = PackSizes.pack(forKey: target.key) {
                    amount = pack.amount
                    unit = pack.unit
                }
            }
        }
        .presentationDetents([.medium])
    }
}
