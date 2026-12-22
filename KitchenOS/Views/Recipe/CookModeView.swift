//
//  CookModeView.swift
//  KitchenOS
//
//  Created by Daniel Gergely on 3/21/26.
//
import SwiftUI

/// One step per screen on the recipe's colour; ingredients beside it where there's room, else in a sheet.
struct CookModeView: View {
    let recipe: Recipe
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var currentStep = 0
    @State private var showsIngredients = false
    @State private var isWide = false

    private var style: BlockStyle { recipe.block }
    private var steps: [String] {
        recipe.instructions.components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
    }
    private var ingredients: [Ingredient] { recipe.orderedIngredients }
    private var isLast: Bool { currentStep >= steps.count - 1 }

    var body: some View {
        HStack(spacing: 0) {
            stepColumn
            if isWide {
                VStack(alignment: .leading, spacing: 12) {
                    SectionTitle(text: "Ingredients")
                    ingredientList
                }
                .padding(20)
                .frame(width: 320)
                .frame(maxHeight: .infinity, alignment: .top)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: 36, style: .continuous))
                .padding(12)
            }
        }
        .background(style.fill.ignoresSafeArea())
        .onGeometryChange(for: Bool.self) { $0.size.width >= 700 } action: { isWide = $0 }
        .sheet(isPresented: Binding(get: { showsIngredients && !isWide }, set: { showsIngredients = $0 })) {
            NavigationStack {
                ingredientList
                    .padding(.horizontal, 20)
                    .navigationTitle("Ingredients")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) { Button("Done") { showsIngredients = false } }
                    }
            }
            .presentationDetents([.medium, .large])
        }
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            #if DEBUG
            currentStep = UserDefaults.standard.integer(forKey: "debugStep")
            if SampleData.screen == "cook", UserDefaults.standard.bool(forKey: "debugIngredients") { showsIngredients = true }
            #endif
        }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }

    private var stepColumn: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text(recipe.title).font(.block(.headline)).lineLimit(1)
                Spacer(minLength: 0)
                Button { dismiss() } label: {
                    Image(systemName: "xmark").font(.body.weight(.heavy)).foregroundStyle(Theme.onBright)
                        .frame(width: 44, height: 44)
                        .background(.white, in: Circle())
                }
                .accessibilityLabel("Close Cook Mode")
            }
            .foregroundStyle(style.ink)
            .padding(.horizontal, 20)
            .padding(.top, 8)

            if steps.isEmpty {
                ContentUnavailableView("No Instructions", systemImage: "text.badge.plus",
                                       description: Text("Add steps to this recipe to cook with them here."))
                    .foregroundStyle(style.ink)
            } else {
                BlockProgress(value: Double(currentStep + 1) / Double(steps.count), track: style.ink.opacity(0.18), fill: style.ink)
                    .padding(.horizontal, 20)
                    .padding(.top, 14)
                TabView(selection: $currentStep) {
                    ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                        ScrollView {
                            VStack(alignment: .leading, spacing: 14) {
                                Text("Step \(index + 1) of \(steps.count)").font(.block(.headline, .bold))
                                SmartInstructionText(step: step, ingredients: ingredients)
                                    .font(.block(.largeTitle, .bold))
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .foregroundStyle(style.ink)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 24)
                            .padding(.vertical, 28)
                        }
                        .tag(index)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
            }

            controls
        }
        .frame(maxWidth: .infinity)
    }

    private var controls: some View {
        HStack(spacing: 10) {
            if !isWide {
                roundButton("list.bullet", label: "Ingredients") { showsIngredients = true }
            }
            roundButton("chevron.left", label: "Previous step") { go(currentStep - 1) }
                .disabled(currentStep == 0)
                .opacity(currentStep == 0 ? 0.45 : 1)
            Button(isLast ? "Done" : "Next") {
                if isLast { dismiss() } else { go(currentStep + 1) }
            }
            .buttonStyle(BlockButtonStyle(fill: Theme.onBright, ink: .white))
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }

    private func roundButton(_ icon: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.headline.weight(.heavy)).foregroundStyle(Theme.onBright)
                .frame(width: 56, height: 56)
                .background(.white, in: Circle())
        }
        .buttonStyle(.pressable)
        .accessibilityLabel(label)
    }

    private func go(_ step: Int) {
        guard steps.indices.contains(step) else { return }
        withAnimation(reduceMotion ? nil : .spring(duration: 0.35, bounce: 0)) { currentStep = step }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    private var ingredientList: some View {
        ScrollView {
            VStack(spacing: 0) {
                ForEach(Array(ingredients.enumerated()), id: \.element.id) { index, ingredient in
                    if index > 0 { Divider() }
                    HStack {
                        Text(ingredient.name).font(.block(.body, .bold)).foregroundStyle(Theme.ink)
                        Spacer(minLength: 8)
                        Text(ingredient.unit.quantity(ingredient.amount)).font(.block(.body, .medium)).foregroundStyle(Theme.muted)
                    }
                    .frame(minHeight: 48)
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .scrollBounceBehavior(.basedOnSize)
    }
}
