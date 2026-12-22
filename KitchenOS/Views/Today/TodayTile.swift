//
//  TodayTile.swift
//  KitchenOS
//
//  The number tiles under today's meals. Which ones show is up to the user (Edit).
//

import SwiftUI
import SwiftData

enum TodayTile: String, CaseIterable, Identifiable {
    case shopping, useSoon, leftoverScore, household, mostCooked, highestRated, totalRecipes, habits

    var id: String { rawValue }

    var title: String {
        switch self {
        case .shopping: "To buy"
        case .useSoon: "Use soon"
        case .leftoverScore: "Leftover score"
        case .household: "Votes this week"
        case .mostCooked: "Most cooked"
        case .highestRated: "Highest rated"
        case .totalRecipes: "Recipes"
        case .habits: "Cooked at home"
        }
    }

    static let storageKey = "todayTiles"
    static let defaults: [TodayTile] = [.shopping, .useSoon, .leftoverScore, .mostCooked]

    /// Saved as a comma-separated list; the old dashboard's choice of widgets is carried over once.
    static func load(_ raw: String?, legacyLayout: Data?) -> [TodayTile] {
        if let raw { return raw.split(separator: ",").compactMap { TodayTile(rawValue: String($0)) } }
        guard let legacyLayout, let old = try? JSONDecoder().decode([LegacySlot].self, from: legacyLayout) else { return defaults }
        let tiles = old.compactMap { slot -> TodayTile? in
            guard case .widget(let type, _) = slot else { return nil }
            return TodayTile(type)
        }
        return tiles.isEmpty ? defaults : tiles.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }

    static func store(_ tiles: [TodayTile]) -> String { tiles.map(\.rawValue).joined(separator: ",") }

    private init(_ widget: LegacyWidget) {
        switch widget {
        case .mostCooked: self = .mostCooked
        case .highestRated: self = .highestRated
        case .habits: self = .habits
        case .shopping: self = .shopping
        case .totalRecipes: self = .totalRecipes
        case .leftoverScore: self = .leftoverScore
        case .useSoon: self = .useSoon
        case .household: self = .household
        }
    }
}

/// The dashboard layout as builds up to 43 stored it.
enum LegacySlot: Codable {
    case empty
    case widget(type: LegacyWidget, size: LegacySize)
    case spanned
}

enum LegacySize: String, Codable { case small, medium, large }

enum LegacyWidget: String, Codable {
    case mostCooked = "Most Cooked"
    case highestRated = "Highest Rated"
    case habits = "Cooking Habits"
    case shopping = "Shopping List"
    case totalRecipes = "Total Recipes"
    case leftoverScore = "Leftover Score"
    case useSoon = "Use Soon"
    case household = "Household"
}

struct TodayTiles: View {
    let isEditing: Bool
    let onOpen: (AppTab) -> Void
    let onRecipe: (Recipe) -> Void

    @Query private var recipes: [Recipe]
    @Query private var meals: [PlannedMeal]
    @Query(filter: #Predicate<ShoppingItem> { $0.isChecked == false && $0.coveredByPantry == false })
    private var toBuy: [ShoppingItem]
    @Query private var pantry: [PantryItem]
    @Query private var preferences: [UserPreferences]
    @Query private var members: [HouseholdMember]

    @AppStorage(TodayTile.storageKey) private var stored: String?
    @AppStorage("dashboardLayout") private var legacyLayout: Data?

    private var tiles: [TodayTile] { TodayTile.load(stored, legacyLayout: legacyLayout) }

    var body: some View {
        let shown = tiles
        let hidden = TodayTile.allCases.filter { !shown.contains($0) }
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 10)], spacing: 10) {
            ForEach(shown) { tile in
                view(tile)
                    .allowsHitTesting(!isEditing)
                    .overlay(alignment: .topTrailing) {
                        if isEditing {
                            editBadge("minus", label: "Remove \(tile.title)") { save(shown.filter { $0 != tile }) }
                        }
                    }
            }
            if isEditing {
                ForEach(hidden) { tile in
                    Button { save(shown + [tile]) } label: {
                        HStack {
                            Text(tile.title).font(.block(.subheadline, .bold)).multilineTextAlignment(.leading)
                            Spacer(minLength: 4)
                            Image(systemName: "plus").font(.headline.weight(.heavy))
                        }
                        .foregroundStyle(Theme.muted)
                        .padding(18)
                        .frame(maxWidth: .infinity, minHeight: 96)
                        .background {
                            RoundedRectangle(cornerRadius: 26, style: .continuous)
                                .strokeBorder(Theme.outline, style: StrokeStyle(lineWidth: 2, dash: [6, 5]))
                        }
                    }
                    .buttonStyle(.pressable)
                    .accessibilityLabel("Show \(tile.title)")
                }
            }
        }
    }

    private func save(_ tiles: [TodayTile]) {
        withAnimation(.snappy) { stored = TodayTile.store(tiles) }
    }

    private func editBadge(_ icon: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.footnote.weight(.black)).foregroundStyle(Theme.ground)
                .frame(width: 28, height: 28)
                .background(Theme.ink, in: Circle())
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(label)
    }

    @ViewBuilder
    private func view(_ tile: TodayTile) -> some View {
        switch tile {
        case .shopping:
            TileBlock(value: "\(toBuy.count)", label: "to buy", style: .card) { onOpen(.shopping) }
        case .useSoon:
            let due = PantryStock.useSoon(pantry).count
            TileBlock(value: "\(due)", label: "use soon", style: due == 0 ? .card : .orange) { onOpen(.pantry) }
        case .leftoverScore:
            let score = LeftoverReport.build(start: Date(), meals: meals, pantry: pantry, recipes: recipes, preferences: preferences.first,
                                             household: HouseholdStore.taste(members: members, meals: meals)).result.score
            TileBlock(value: score.map { "\($0)" } ?? "–", label: "leftover score", style: score == nil ? .card : .green) { onOpen(.plan) }
        case .household:
            let votes = weekVotes
            TileBlock(value: "\(votes.likes) 👍 \(votes.dislikes) 👎", label: "last 7 days", style: .card)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(votes.likes) likes, \(votes.dislikes) dislikes in the last 7 days")
        case .mostCooked:
            let top = recipes.max { $0.timesCooked < $1.timesCooked }.flatMap { $0.timesCooked > 0 ? $0 : nil }
            RecipeTile(recipe: top, caption: top.map { "Cooked \($0.timesCooked)×" } ?? tile.title, style: .pink, onTap: onRecipe)
        case .highestRated:
            let top = recipes.filter { $0.averageRating != nil }.max { ($0.averageRating ?? 0) < ($1.averageRating ?? 0) }
            RecipeTile(recipe: top, caption: top?.averageRating.map { "★ " + $0.formatted(.number.precision(.fractionLength(0...1))) } ?? tile.title,
                       style: .yellow, onTap: onRecipe)
        case .totalRecipes:
            TileBlock(value: "\(recipes.count)", label: recipes.count == 1 ? "recipe" : "recipes", style: .blue) { onOpen(.recipes) }
        case .habits:
            let done = meals.filter(\.isCompleted)
            let home = done.filter { $0.cookingType == .homeCooked }.count
            TileBlock(value: done.isEmpty ? "–" : (Double(home) / Double(done.count)).formatted(.percent.precision(.fractionLength(0))),
                      label: "cooked at home", style: .card)
        }
    }

    private var weekVotes: (likes: Int, dislikes: Int) {
        let start = Calendar.current.date(byAdding: .day, value: -7, to: Calendar.current.startOfDay(for: Date())) ?? .distantPast
        let values = meals.filter { ($0.day?.date ?? .distantPast) >= start }.flatMap { HouseholdStore.resolvedVotes($0).values }
        return (values.filter { $0 > 0 }.count, values.filter { $0 < 0 }.count)
    }
}

private struct TileBlock: View {
    let value: String
    let label: String
    let style: BlockStyle
    var action: (() -> Void)?

    var body: some View {
        StatBlock(value: value, label: label, style: style, action: action)
            .frame(minHeight: 96)
    }
}

private struct RecipeTile: View {
    let recipe: Recipe?
    let caption: String
    let style: BlockStyle
    let onTap: (Recipe) -> Void

    var body: some View {
        Button { if let recipe { onTap(recipe) } } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(caption).font(.block(.caption, .bold))
                Text(recipe?.title ?? "–").font(.block(.subheadline, .heavy)).lineLimit(3).minimumScaleFactor(0.85)
                    .multilineTextAlignment(.leading)
            }
            .foregroundStyle(style.ink)
            .padding(.leading, 18)
            .padding(.vertical, 12)
            .padding(.trailing, 66)
            .frame(maxWidth: .infinity, minHeight: 96, alignment: .leading)
            .background(alignment: .trailing) {
                Plate(imageData: recipe?.image, symbol: .food(recipe?.type ?? .mainDish), size: 82)
                    .foregroundStyle(style.ink)
                    .offset(x: 22)
            }
            .background(style.fill)
            .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        }
        .buttonStyle(.pressable)
        .disabled(recipe == nil)
        .accessibilityElement(children: .combine)
    }
}
