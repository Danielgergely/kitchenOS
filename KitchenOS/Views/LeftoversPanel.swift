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

    var body: some View {
        let report = makeReport()
        if !report.leftovers.isEmpty || report.result.score != nil {
            VStack(alignment: .leading, spacing: 8) {
                header(report)
                if isExpanded {
                    VStack(alignment: .leading, spacing: 14) {
                        ForEach(report.leftovers) { leftover in
                            row(leftover, suggestions: report.suggestions(for: leftover))
                        }
                    }
                    .padding(.bottom, 8)
                }
            }
            .foregroundStyle(Theme.ink)
            .padding(.horizontal, 18)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.blockRadius, style: .continuous))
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
                Text(report.leftovers.isEmpty ? "Nothing left over" : "\(report.leftovers.count) left over")
                    .font(.block(.headline))
                Spacer()
                if let score = report.result.score {
                    Text("Score \(score)")
                        .font(.block(.subheadline, .bold))
                        .foregroundStyle(Theme.onBright)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .background(Theme.green, in: Capsule())
                }
                if !report.leftovers.isEmpty {
                    Image(systemName: "chevron.down")
                        .rotationEffect(.degrees(isExpanded ? 0 : -90))
                        .foregroundStyle(.secondary)
                }
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(report.leftovers.isEmpty)
    }

    private func row(_ leftover: LeftoverPlanner.Leftover, suggestions: [LeftoverSuggester.Suggestion]) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(LeftoverText.line(leftover))
                    .font(.block(.subheadline, .bold))
                ForEach(suggestions) { suggestion in
                    HStack(spacing: 8) {
                        Text("\(suggestion.title) · \(LeftoverText.slot(suggestion.slot))")
                            .font(.block(.footnote, .semibold))
                            .foregroundStyle(Theme.muted)
                            .lineLimit(2)
                        Spacer(minLength: 0)
                        Button("Plan") {
                            guard let recipe = recipes.first(where: { $0.id == suggestion.recipeID }) else { return }
                            HapticManager.notification(type: .success)
                            onPlan(recipe, suggestion.slot)
                        }
                        .buttonStyle(PlanPillStyle())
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
                Image(systemName: "ellipsis").font(.body.weight(.heavy)).foregroundStyle(Theme.muted)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("More for \(leftover.name)")
        }
    }
}

/// Small "Plan" pill inside hint cards, with a full-size touch area.
struct PlanPillStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.block(.subheadline))
            .foregroundStyle(Theme.ground)
            .padding(.horizontal, 16)
            .frame(minHeight: 36)
            .background(Theme.ink, in: Capsule())
            .frame(minHeight: 44)
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.7 : 1)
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
            ThemedForm {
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
