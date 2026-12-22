//
//  RecipeSquare.swift
//  KitchenOS
//
//  Created by Daniel Gergely on 2/16/26.
//
import SwiftUI
import SwiftData

/// A coloured tile: title on top, the dish on a plate leaving the bottom corner.
struct DishTile: View {
    let title: String
    let caption: String
    var imageData: Data?
    var symbol: PlateSymbol
    let style: BlockStyle
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Color.clear
            .aspectRatio(typeSize.isAccessibilitySize ? 1.7 : 0.94, contentMode: .fit)
            .overlay {
                GeometryReader { geo in
                    let plate = geo.size.width * (typeSize.isAccessibilitySize ? 0.42 : 0.7)
                    ZStack(alignment: .topLeading) {
                        Plate(imageData: imageData, symbol: symbol, size: plate)
                            .offset(x: geo.size.width - plate * 0.84, y: geo.size.height - plate * 0.8)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(title).font(.block(.headline, .heavy)).lineLimit(2).minimumScaleFactor(0.8).lineHeight(.tight)
                                .multilineTextAlignment(.leading)
                            Text(caption).font(.block(.footnote, .bold)).lineLimit(1)
                        }
                        .padding(16)
                    }
                    .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
                }
            }
            .foregroundStyle(style.ink)
            .background(style.fill)
            .clipShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
            .accessibilityElement(children: .combine)
    }
}

struct RecipeSquare: View {
    let recipe: Recipe

    var onRemove: (() -> Void)? = nil

    @State private var showingRemoveConfirmation = false
    @State private var showingPlanner = false
    @State private var exportFile: ExportFile?

    private var caption: String {
        var parts = ["\(recipe.prepTime.totalMinutes) min"]
        if let rating = recipe.averageRating { parts.append("★ " + rating.formatted(.number.precision(.fractionLength(0...1)))) }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        // A deleted or detached recipe is hidden at once.
        if !recipe.isDeleted, recipe.modelContext != nil {
            DishTile(title: recipe.title, caption: caption, imageData: recipe.image, symbol: .food(recipe.type), style: recipe.block)
                .contextMenu {
                    Button("Plan Meal...", systemImage: "calendar.badge.plus") { showingPlanner = true }
                    Button("Share Recipe...", systemImage: "square.and.arrow.up") {
                        if let url = DataExchangeService.exportRecipe(recipe) { exportFile = ExportFile(url: url) }
                    }
                    CookbookMenu(recipe: recipe)
                    if onRemove != nil {
                        Divider()
                        Button("Remove from Cookbook", systemImage: "minus.circle", role: .destructive) { showingRemoveConfirmation = true }
                    }
                }
                .sheet(isPresented: $showingPlanner) { MealPlannerSheet(recipe: recipe) }
                .sheet(item: $exportFile) { ShareSheet(activityItems: [$0.url]) }
                .confirmationDialog("Remove recipe from Cookbook?", isPresented: $showingRemoveConfirmation, titleVisibility: .visible) {
                    Button("Remove", role: .destructive) { onRemove?() }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("“\(recipe.title)” stays in your library.")
                }
        }
    }
}

/// Puts a recipe into a cookbook, or takes it out.
private struct CookbookMenu: View {
    let recipe: Recipe
    @Query(sort: \RecipeBook.title) private var books: [RecipeBook]

    var body: some View {
        if !books.isEmpty {
            Picker(selection: Binding(get: { recipe.book?.id }, set: { id in
                withAnimation { recipe.book = books.first { $0.id == id } }
            })) {
                Text("None").tag(UUID?.none)
                ForEach(books) { Text($0.title).tag(UUID?.some($0.id)) }
            } label: {
                Label("Cookbook", systemImage: "books.vertical")
            }
            .pickerStyle(.menu)
        }
    }
}

extension [GridItem] {
    /// Dish tiles go one per row at the largest text sizes, so titles don't get cut.
    static func dishTiles(_ size: DynamicTypeSize) -> [GridItem] {
        size.isAccessibilitySize ? [GridItem(.adaptive(minimum: 280, maximum: 480), spacing: 12)]
            : [GridItem(.adaptive(minimum: 160, maximum: 260), spacing: 12)]
    }
}
