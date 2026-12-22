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
    /// Presented as a sheet rather than pushed.
    var showsClose = false
    
    @State private var isShowingEditSheet = false
    @State private var deleteWhenGone = false
    @State private var animatingIngredientId: UUID? = nil
    
    @State private var isShowingCookingMode = false
    @State private var exportFile: ExportFile?
    @State private var showExportFailed = false
    
    @State private var isWide = false
    /// nil until the stepper is touched; then the number of people the amounts are scaled to.
    @State private var servingsOverride: Int?

    /// A shared-plan snapshot isn't in the library, so it can't be edited.
    private var isInLibrary: Bool { recipe.modelContext != nil }
    private var style: BlockStyle { recipe.block }
    private var baseServings: Int? { recipe.servings.flatMap { $0 > 0 ? $0 : nil } }
    private var servings: Int { servingsOverride ?? baseServings ?? 1 }
    private var factor: Double { baseServings.map { Double(servings) / Double($0) } ?? 1 }
    private var steps: [String] {
        recipe.instructions.components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
    }

    var body: some View {
        Group {
            if isWide { wideLayout } else { phoneLayout }
        }
        .onGeometryChange(for: Bool.self) { $0.size.width >= 700 } action: { isWide = $0 }
        #if DEBUG
        .onAppear {
            if SampleData.screen == "cook" { isShowingCookingMode = true }
            if SampleData.screen == "editor" { isShowingEditSheet = true }
        }
        #endif
        .navigationBarTitleDisplayMode(.inline)
        .toolbarColorScheme(isWide ? nil : (style == .aubergine ? .dark : .light), for: .navigationBar)
        .toolbar {
            if showsClose {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { dismiss() }
                }
            }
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
            if isInLibrary {
                ToolbarItem(placement: .primaryAction) {
                    Button("Edit") { isShowingEditSheet = true }.tint(isWide ? Theme.ink : style.ink)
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
    
    // MARK: Layouts

    private var phoneLayout: some View {
        ScrollView {
            VStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 16) {
                    header.padding(.trailing, 24)
                    HStack {
                        Spacer()
                        Plate(imageData: recipe.image, symbol: .food(recipe.type), size: 290).offset(x: 44)
                    }
                    .padding(.bottom, -96)
                }
                .foregroundStyle(style.ink)
                .padding(.horizontal, 20)
                .padding(.top, 4)
                // Runs far up for pull-down, and sideways under the Duo's vertical bars.
                .background { style.fill.padding(.top, -1000).padding(.bottom, -40).padding(.horizontal, -200) }

                VStack(alignment: .leading, spacing: 28) {
                    ingredientsList
                    stepsList
                    RecipeStatsCard(recipe: recipe)
                }
                .padding(20)
                .padding(.top, 4)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.card, in: UnevenRoundedRectangle(topLeadingRadius: 36, topTrailingRadius: 36, style: .continuous))
            }
        }
        .safeAreaInset(edge: .bottom) {
            cookButton.padding(.horizontal, 16).padding(.vertical, 8)
        }
        .background(Theme.card.ignoresSafeArea())
    }

    /// iPad and unfolded Duo: the dish stays put on its colour, the text scrolls beside it.
    private var wideLayout: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 16) {
                header.padding(.trailing, 16)
                Spacer(minLength: 0)
                cookButton
            }
            .foregroundStyle(style.ink)
            .padding(28)
            .frame(maxWidth: 460, maxHeight: .infinity, alignment: .topLeading)
            .background {
                GeometryReader { geo in
                    let size = min(geo.size.width * 0.95, geo.size.height * 0.72)
                    Plate(imageData: recipe.image, symbol: .food(recipe.type), size: size)
                        .foregroundStyle(style.ink)
                        .position(x: geo.size.width - size * 0.36, y: geo.size.height * 0.6)
                }
            }
            .background(style.fill)
            .clipShape(RoundedRectangle(cornerRadius: 36, style: .continuous))
            .padding(.leading, 16)
            .padding(.bottom, 12)

            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    ingredientsList
                    stepsList
                    RecipeStatsCard(recipe: recipe)
                }
                .padding(24)
                .frame(maxWidth: 720, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
        }
        .background(Theme.card.ignoresSafeArea())
    }

    private var cookButton: some View {
        Button { isShowingCookingMode = true } label: { Label("Cook", systemImage: "play.fill") }
            .buttonStyle(.block)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("\(recipe.prepTime.totalMinutes) min · \(recipe.type.info.name)")
                .font(.block(.subheadline, .bold))
            Text(recipe.title)
                .font(.block(.largeTitle, .black))
                .lineHeight(.tight)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            if !recipe.summary.isEmpty {
                Text(recipe.summary)
                    .font(.block(.body, .medium))
                    .lineLimit(4)
            }
            if !(recipe.tags ?? []).isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(recipe.tags ?? []) { TagPill(tag: $0, isSelected: false) }
                    }
                }
            }
        }
    }

    private var servingsStepper: some View {
        HStack(spacing: 4) {
            stepButton("minus", label: "Fewer servings", to: servings - 1)
            Text("\(servings)").font(.block(.headline, .black)).monospacedDigit().frame(minWidth: 26)
                .contentTransition(.numericText())
            stepButton("plus", label: "More servings", to: servings + 1)
        }
        .foregroundStyle(Theme.ink)
        .background(Theme.raised, in: Capsule())
        .animation(.snappy, value: servings)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Servings")
        .accessibilityValue("\(servings)")
    }

    private func stepButton(_ icon: String, label: String, to value: Int) -> some View {
        Button { servingsOverride = value } label: {
            Image(systemName: icon).font(.subheadline.weight(.heavy)).frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .disabled(!(1...40).contains(value))
        .accessibilityLabel(label)
    }

    private var ingredientsList: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                SectionTitle(text: baseServings == nil ? "Ingredients" : (servings == 1 ? "For 1 person" : "For \(servings) people"))
                Spacer()
                if baseServings != nil { servingsStepper }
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
                }
                .buttonStyle(.blockSecondary)
            }
        }
    }

    private var stepsList: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionTitle(text: "Method")
            if steps.isEmpty {
                ContentUnavailableView("No Instructions", systemImage: "text.badge.plus", description: Text("Tap Edit to add step-by-step instructions."))
            } else {
                ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                    HStack(alignment: .top, spacing: 12) {
                        Text("\(index + 1)")
                            .font(.block(.subheadline, .black))
                            .foregroundStyle(style.ink)
                            .frame(minWidth: 32, minHeight: 32)
                            .background(style.fill, in: Circle())
                            .accessibilityHidden(true)
                        Text(step)
                            .font(.body)
                            .lineSpacing(4)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.vertical, 6)
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("Step \(index + 1). \(step)")
                }
            }
        }
    }

    private func ingredientRow(for ingredient: Ingredient) -> some View {
        let isAdded = animatingIngredientId == ingredient.id
        let amount = ingredient.amount * factor
        return HStack(spacing: 8) {
            Text(ingredient.name)
                .font(.block(.body, .bold))
            Spacer(minLength: 8)
            Text(ingredient.unit.quantity(amount))
                .font(.block(.body, .medium))
                .foregroundStyle(Theme.muted)
                .contentTransition(.numericText())
            Button {
                addToCart(ingredient)
            } label: {
                Image(systemName: isAdded ? "checkmark" : "plus")
                    .font(.subheadline.weight(.heavy))
                    .foregroundStyle(Theme.ink)
                    .contentTransition(.symbolEffect(.replace))
                    .frame(minWidth: 44, minHeight: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Add \(ingredient.name) to shopping list")
        }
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
