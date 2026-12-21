//
//  CookModeView.swift
//  KitchenOS
//
//  Created by Daniel Gergely on 3/21/26.
//
import SwiftUI

struct CookModeView: View {
    let recipe: Recipe
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var completedSteps: Set<Int> = []
    @State private var currentStep = 0
    @State private var showsIngredients = false

    private var steps: [String] {
        recipe.instructions.components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
    }
    private var ingredients: [Ingredient] { recipe.ingredients ?? [] }

    var body: some View {
        Group {
            if sizeClass == .compact { compactLayout } else { regularLayout }
        }
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            #if DEBUG
            if SampleData.screen == "cook", UserDefaults.standard.bool(forKey: "debugIngredients") { showsIngredients = true }
            #endif
        }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }

    // MARK: Compact: one step per screen

    private var compactLayout: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(recipe.title)
                        .font(.headline)
                        .lineLimit(1)
                    if !steps.isEmpty {
                        ProgressView(value: Double(currentStep + 1), total: Double(steps.count))
                            .tint(.orange)
                            .accessibilityHidden(true)
                    }
                }
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.body.weight(.bold))
                        .frame(width: 44, height: 44)
                        .background(.regularMaterial, in: Circle())
                }
                .foregroundStyle(.primary)
                .accessibilityLabel("Close Cook Mode")
            }
            .padding(.horizontal)
            .padding(.top, 8)

            if steps.isEmpty {
                ContentUnavailableView("No Instructions", systemImage: "text.badge.plus", description: Text("Add steps to this recipe to cook with them here."))
            } else {
                TabView(selection: $currentStep) {
                    ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                        ScrollView {
                            VStack(alignment: .leading, spacing: 16) {
                                Text("Step \(index + 1) of \(steps.count)")
                                    .font(.system(.subheadline, design: .rounded, weight: .bold))
                                    .foregroundStyle(.orange)
                                    .textCase(.uppercase)
                                SmartInstructionText(step: step, ingredients: ingredients)
                                    .font(.title.weight(.medium))
                                    .lineSpacing(8)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 24)
                            .padding(.vertical, 24)
                        }
                        .tag(index)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
            }

            HStack(spacing: 12) {
                Button {
                    showsIngredients = true
                } label: {
                    Label("Ingredients", systemImage: "list.bullet")
                        .frame(minHeight: 28)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)

                Spacer(minLength: 0)

                Button {
                    go(currentStep - 1)
                } label: {
                    Image(systemName: "chevron.left")
                        .frame(minWidth: 28, minHeight: 28)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .disabled(currentStep == 0)
                .accessibilityLabel("Previous step")

                Button {
                    if currentStep >= steps.count - 1 { dismiss() } else { go(currentStep + 1) }
                } label: {
                    Text(currentStep >= steps.count - 1 ? "Done" : "Next")
                        .font(.headline)
                        .frame(minWidth: 56, minHeight: 28)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .tint(.orange)
            }
            .padding()
        }
        .background(Color(.systemBackground))
        .sheet(isPresented: $showsIngredients) {
            NavigationStack {
                ingredientList
                    .navigationTitle("Ingredients")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) { Button("Done") { showsIngredients = false } }
                    }
            }
            .presentationDetents([.medium, .large])
        }
    }

    private func go(_ step: Int) {
        guard steps.indices.contains(step) else { return }
        withAnimation(reduceMotion ? nil : .spring(duration: 0.35, bounce: 0)) { currentStep = step }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    // MARK: Regular: steps + ingredient side panel

    private var regularLayout: some View {
        GeometryReader { geo in
            ZStack(alignment: .topTrailing) {
                HStack(spacing: 0) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            hero
                            VStack(alignment: .leading, spacing: 28) {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("Cook Mode")
                                        .font(.caption.bold())
                                        .foregroundStyle(.orange)
                                    Text(recipe.title)
                                        .font(.largeTitle.bold())
                                }
                                ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                                    stepRow(index, step)
                                }
                            }
                            .padding(40)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .background(Color(.systemBackground))

                    Divider()

                    VStack(alignment: .leading, spacing: 0) {
                        Text("Ingredients")
                            .font(.title3.bold())
                            .padding(.top, 80)
                            .padding([.horizontal, .bottom])
                        ingredientList
                    }
                    .frame(width: min(max(geo.size.width * 0.3, 280), 400))
                    .background(Color(.secondarySystemBackground).opacity(0.4))
                }

                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.body.weight(.bold))
                        .frame(width: 44, height: 44)
                        .background(.regularMaterial, in: Circle())
                }
                .foregroundStyle(.primary)
                .accessibilityLabel("Close Cook Mode")
                .padding(.trailing, 20)
                .padding(.top, 40)
            }
        }
        .ignoresSafeArea()
    }

    @ViewBuilder
    private var hero: some View {
        if let data = recipe.image, let uiImage = UIImage(data: data) {
            Image(uiImage: uiImage)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(height: 250)
                .clipped()
                .overlay(LinearGradient(stops: [.init(color: .clear, location: 0.5), .init(color: Color(.systemBackground), location: 1)], startPoint: .top, endPoint: .bottom))
        } else {
            Color.clear.frame(height: 40)
        }
    }

    private func stepRow(_ index: Int, _ step: String) -> some View {
        let done = completedSteps.contains(index)
        return HStack(alignment: .top, spacing: 20) {
            Button {
                withAnimation(reduceMotion ? nil : .spring(duration: 0.3, bounce: 0.3)) {
                    if done { completedSteps.remove(index) } else {
                        completedSteps.insert(index)
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    }
                }
            } label: {
                Image(systemName: done ? "checkmark.circle.fill" : "circle")
                    .font(.system(.title, weight: .regular))
                    .foregroundStyle(done ? Color.green : Color.secondary)
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel("Step \(index + 1)")
            .accessibilityValue(done ? "Done" : "Not done")

            SmartInstructionText(step: step, ingredients: ingredients)
                .font(.title3)
                .lineSpacing(8)
                .opacity(done ? 0.3 : 1)
                .padding(.top, 8)
        }
    }

    private var ingredientList: some View {
        List(ingredients) { ingredient in
            VStack(alignment: .leading, spacing: 2) {
                Text(ingredient.name).font(.body.weight(.semibold))
                Text(ingredient.unit.quantity(ingredient.amount)).font(.subheadline).foregroundStyle(.secondary)
            }
            .listRowBackground(Color.clear)
            .accessibilityElement(children: .combine)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
    }
}
