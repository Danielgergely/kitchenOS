//
//  RecipeDetailView.swift
//  KitchenOS
//
//  Created by Daniel Gergely on 2/18/26.
//
import SwiftUI
import SwiftData

struct RecipeDetailView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    
    let recipe: Recipe
    
    @State private var isShowingEditSheet = false
    @State private var deleteWhenGone = false
    @State private var animatingIngredientId: UUID? = nil
    
    @State private var isShowingCookingMode = false
    @State private var exportFile: ExportFile?
    @State private var showExportFailed = false
    
    @Environment(\.horizontalSizeClass) private var sizeClass
    /// nil until the stepper is touched; then the number of people the amounts are scaled to.
    @State private var servingsOverride: Int?

    private var isRegular: Bool { sizeClass == .regular }
    private var baseServings: Int? { recipe.servings.flatMap { $0 > 0 ? $0 : nil } }
    private var servings: Int { servingsOverride ?? baseServings ?? 1 }
    private var factor: Double { baseServings.map { Double(servings) / Double($0) } ?? 1 }
    private var steps: [String] {
        recipe.instructions.components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                hero
                VStack(alignment: .leading, spacing: 24) {
                    header
                    RecipeStatsCard(recipe: recipe)
                    Button {
                        isShowingCookingMode = true
                    } label: {
                        Label("Start Cooking", systemImage: "play.fill")
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: 28)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .tint(.orange)

                    if isRegular {
                        HStack(alignment: .top, spacing: 32) {
                            ingredientsCard.frame(width: 380)
                            stepsList.frame(maxWidth: .infinity, alignment: .leading)
                        }
                    } else {
                        ingredientsCard
                        stepsList
                    }
                }
                .padding(isRegular ? 32 : 16)
                .frame(maxWidth: 1100)
                .frame(maxWidth: .infinity)
            }
        }
        .background(Color(.systemGroupedBackground))
        .ignoresSafeArea(edges: .top)
        #if DEBUG
        .onAppear {
            if SampleData.screen == "cook" { isShowingCookingMode = true }
            if SampleData.screen == "editor" { isShowingEditSheet = true }
        }
        #endif
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    if let url = DataExchangeService.exportRecipe(recipe) {
                        exportFile = ExportFile(url: url)
                    } else {
                        showExportFailed = true
                    }
                } label: {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
            }
            ToolbarItem(placement: .primaryAction) {
                Button("Edit") {
                    isShowingEditSheet = true
                }
            }
        }
        .sheet(isPresented: $isShowingEditSheet) {
            RecipeEditorSheet(recipeToEdit: recipe) {
                deleteWhenGone = true
                dismiss()
            }
        }
        .onDisappear {
            guard deleteWhenGone else { return }
            RecipeDeletion.delete(recipe, in: modelContext)
            try? RecipeDeletion.save(modelContext)
        }
        .alert("Export Failed", isPresented: $showExportFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("The file could not be created. Please try again.")
        }
        .sheet(item: $exportFile) { file in
            ShareSheet(activityItems: [file.url])
        }
        .fullScreenCover(isPresented: $isShowingCookingMode) {
            CookModeView(recipe: recipe)
        }
    }
    
    @ViewBuilder
    private var hero: some View {
        let height: CGFloat = isRegular ? 380 : 280
        if let data = recipe.image, let uiImage = UIImage(data: data) {
            Image(uiImage: uiImage)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(maxWidth: .infinity)
                .frame(height: height)
                .clipped()
                .accessibilityHidden(true)
        } else {
            RecipePlaceholder(type: recipe.type, iconSize: 88)
                .padding(.top, 48)
                .frame(height: height)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(recipe.title)
                .font(.largeTitle.bold())
                .fixedSize(horizontal: false, vertical: true)
            if !recipe.summary.isEmpty {
                Text(recipe.summary)
                    .font(.body)
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 16) {
                Label("\(recipe.prepTime.totalMinutes) min", systemImage: "clock")
                Label {
                    Text(recipe.type.info.name)
                } icon: {
                    Image(recipe.type.info.icon)
                        .renderingMode(.template)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 16, height: 16)
                }
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .padding(.top, 4)

            if !(recipe.tags ?? []).isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(recipe.tags ?? []) { tag in
                            TagPill(tag: tag, isSelected: false)
                        }
                    }
                }
                .padding(.top, 4)
            }
        }
    }

    private var ingredientsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Ingredients")
                .font(.system(.title2, design: .rounded, weight: .bold))
                .accessibilityAddTraits(.isHeader)

            if baseServings != nil {
                Stepper(value: Binding(get: { servings }, set: { servingsOverride = $0 }), in: 1...40) {
                    Text("^[\(servings) serving](inflect: true)")
                        .font(.headline)
                        .contentTransition(.numericText())
                }
                .animation(.snappy, value: servings)
            }

            let items = recipe.ingredients ?? []
            if items.isEmpty {
                Text("No ingredients yet.").foregroundStyle(.secondary)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, ingredient in
                        if index > 0 { Divider() }
                        ingredientRow(for: ingredient)
                    }
                }
                Button {
                    addAllToCart()
                } label: {
                    Label("Add All to Shopping List", systemImage: "cart.badge.plus")
                        .frame(maxWidth: .infinity, minHeight: 28)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
            }
        }
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private var stepsList: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Instructions")
                .font(.system(.title2, design: .rounded, weight: .bold))
                .accessibilityAddTraits(.isHeader)
            if steps.isEmpty {
                ContentUnavailableView("No Instructions", systemImage: "text.badge.plus", description: Text("Tap Edit to add step-by-step instructions."))
            } else {
                ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                    HStack(alignment: .top, spacing: 12) {
                        Text("\(index + 1)")
                            .font(.subheadline.bold())
                            .foregroundStyle(.white)
                            .frame(minWidth: 28, minHeight: 28)
                            .background(Color.orange, in: Circle())
                            .accessibilityHidden(true)
                        Text(step)
                            .font(.body)
                            .lineSpacing(4)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(16)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("Step \(index + 1). \(step)")
                }
            }
        }
    }

    private func ingredientRow(for ingredient: Ingredient) -> some View {
        let isAdded = animatingIngredientId == ingredient.id
        let amount = ingredient.amount * factor
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(ingredient.name)
                    .font(.body.weight(.semibold))
                Text(ingredient.unit.quantity(amount))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText())
            }
            Spacer(minLength: 8)
            Button {
                addToCart(ingredient)
            } label: {
                Image(systemName: isAdded ? "checkmark.circle.fill" : "cart.badge.plus")
                    .font(.title3)
                    .foregroundStyle(isAdded ? Color.green : Color.accentColor)
                    .contentTransition(.symbolEffect(.replace))
                    .frame(minWidth: 44, minHeight: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Add \(ingredient.name) to shopping list")
        }
        .padding(.vertical, 4)
        .animation(.snappy, value: factor)
    }

    private func addAllToCart() {
        withAnimation(.spring()) {
            for ingredient in recipe.ingredients ?? [] {
                ShoppingListAggregator.add(
                    name: ingredient.name,
                    amount: ingredient.amount * factor,
                    unit: ingredient.unit,
                    to: modelContext
                )
            }
            HapticManager.impact(style: .light)
        }
    }

    private func addToCart(_ ingredient: Ingredient) {
        ShoppingListAggregator.add(
            name: ingredient.name,
            amount: ingredient.amount * factor,
            unit: ingredient.unit,
            to: modelContext
        )

        withAnimation(.spring()) {
            animatingIngredientId = ingredient.id
        }
        
        // Clear the animation state
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            animatingIngredientId = nil
        }
    }
}
