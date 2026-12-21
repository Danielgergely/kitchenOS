//
//  LeftoverTests.swift
//  KitchenOSTests
//
//  "Nothing left over": pack sizes, the leftover planner, suggestions and the
//  SwiftData report.
//

import Foundation
import Testing
import SwiftData
@testable import KitchenOS

private let calendar = Calendar.current
/// Monday 21 Dec 2026.
private let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 21, hour: 10))!

private func day(_ offset: Int) -> Date {
    calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: now))!
}

private func use(_ name: String, _ amount: Double, _ unit: KitchenOS.Unit) -> LeftoverPlanner.Use {
    .init(name: name, amount: amount, unit: unit)
}

private func meal(_ offset: Int, _ type: MealType = .dinner, _ uses: LeftoverPlanner.Use...) -> LeftoverPlanner.Meal {
    .init(date: day(offset).addingTimeInterval(18 * 3600), type: type, uses: uses)
}

/// Built-in sizes only, so overrides on the test host don't leak in.
private func builtIn(_ key: String) -> PackSize? { PackSizes.builtIn(forKey: key) }

private func plan(_ meals: [LeftoverPlanner.Meal], stock: [LeftoverPlanner.Stock] = []) -> LeftoverPlanner.Result {
    LeftoverPlanner.plan(meals: meals, stock: stock, now: now, calendar: calendar, pack: builtIn)
}

@MainActor
struct PackSizeTests {

    @Test func everyKeyIsItsOwnCanonicalKey() {
        for key in PackSizes.keys {
            #expect(IngredientNormalizer.canonicalKey(key) == key, "\(key)")
        }
    }

    @Test func aliasesAndDescriptorsResolve() {
        #expect(IngredientNormalizer.canonicalKey("Rahm") == "cream")
        #expect(IngredientNormalizer.canonicalKey("double cream") == "cream")
        #expect(IngredientNormalizer.canonicalKey("Crème fraîche") == "crème fraîche")
        #expect(IngredientNormalizer.canonicalKey("fresh coriander") == "coriander")
        #expect(IngredientNormalizer.canonicalKey("Koriander") == "coriander")
        #expect(IngredientNormalizer.canonicalKey("bunch coriander") == "coriander")
        #expect(IngredientNormalizer.canonicalKey("ground beef") == "minced meat")
        #expect(IngredientNormalizer.canonicalKey("Mushrooms") == "mushroom")
        #expect(IngredientNormalizer.canonicalKey("spring onions") == "spring onion")
        #expect(IngredientNormalizer.canonicalKey("chopped tomatoes") == "chopped tomatoes")
        // Unchanged behaviour for existing keys
        #expect(IngredientNormalizer.canonicalKey("chopped onions") == "onion")
        #expect(IngredientNormalizer.canonicalKey("all-purpose flour") == "flour")
    }

    @Test func purchaseRoundsUpToWholePacks() {
        #expect(PackSizes.purchase(name: "cream", amount: 150, unit: .ml) == (250, .ml))
        #expect(PackSizes.purchase(name: "Rahm", amount: 3, unit: .dl) == (500, .ml))
        #expect(PackSizes.purchase(name: "cream", amount: 250, unit: .ml) == (250, .ml))
        #expect(PackSizes.purchase(name: "tortillas", amount: 3, unit: .piece) == (8, .piece))
        #expect(PackSizes.purchase(name: "coconut milk", amount: 1, unit: .pack) == (400, .ml))
        #expect(PackSizes.purchase(name: "rice", amount: 300, unit: .g) == (300, .g))
        #expect(PackSizes.purchase(name: "cream", amount: 2, unit: .slice) == (2, .slice))   // can't bridge
    }

    @Test func bridgesPiecesAndSpoonsThroughGrams() throws {
        let coriander = try #require(builtIn("coriander"))
        #expect(coriander.quantity(1, .piece) == 30)
        #expect(abs(coriander.quantity(2, .tbsp)! - 2 * 14.7868 * 0.27) < 0.01)
        let celery = try #require(builtIn("celery"))
        #expect(celery.quantity(80, .g) == 2)
        #expect(celery.description == "1 bunch (8 pieces)")
        #expect(try #require(builtIn("cream")).description == "250 ml")
    }

    @Test func overridesWinAndCanBeRemoved() throws {
        let defaults = try #require(UserDefaults(suiteName: "PackSizeTests"))
        defaults.removePersistentDomain(forName: "PackSizeTests")
        PackSizes.setOverride((500, .ml), forKey: "cream", defaults: defaults)
        #expect(PackSizes.pack(forKey: "cream", defaults: defaults)?.amount == 500)
        #expect(PackSizes.pack(forKey: "cream", defaults: defaults)?.openedKeepDays == 4)
        PackSizes.setOverride((1, .kg), forKey: "dragon fruit", defaults: defaults)
        #expect(PackSizes.pack(forKey: "dragon fruit", defaults: defaults)?.unit == .kg)
        PackSizes.setOverride(nil, forKey: "cream", defaults: defaults)
        #expect(PackSizes.pack(forKey: "cream", defaults: defaults)?.amount == 250)
    }
}

@MainActor
struct LeftoverPlannerTests {

    @Test func remainderOfAnOpenedPack() throws {
        let result = plan([meal(0, .dinner, use("cream", 150, .ml))])
        let cream = try #require(result.leftovers.first)
        #expect(cream.amount == 100 && cream.unit == .ml)
        #expect(cream.lastUsed == day(0))
        #expect(cream.keepsUntil == day(4))          // opened Monday, 4 days
        #expect(LeftoverText.line(cream).hasPrefix("100 ml cream left after"))
        let ingredient = try #require(result.ingredients.first)
        #expect(ingredient.needed == 150 && ingredient.bought == 250 && ingredient.packsBought == 1 && ingredient.remainder == 100)
        #expect(result.score == 60)
    }

    @Test func convertsUnitsAndUsesThePackUp() {
        let result = plan([
            meal(0, .lunch, use("Rahm", 1.5, .dl)),
            meal(1, .dinner, use("cream", 100, .g)),      // density 1
        ])
        #expect(result.leftovers.isEmpty)
        #expect(result.score == 100)
        #expect(result.ingredients.first?.needed == 250)
    }

    @Test func pantryStockIsUsedBeforeBuying() throws {
        let stock = [LeftoverPlanner.Stock(key: "cream", amount: 1, unit: .dl, useBy: day(3))]
        let result = plan([meal(0, .dinner, use("cream", 150, .ml))], stock: stock)
        let ingredient = try #require(result.ingredients.first)
        #expect(ingredient.bought == 250 && ingredient.remainder == 200)
        #expect(result.leftovers.map(\.amount) == [200])
        #expect(result.score == 20)            // 50 of the 250 bought

        let enough = plan([meal(0, .dinner, use("cream", 150, .ml))],
                          stock: [.init(key: "cream", amount: 500, unit: .ml, useBy: day(2))])
        #expect(enough.ingredients.first?.bought == 0)
        #expect(enough.score == nil)
        #expect(enough.leftovers.first?.amount == 350)
        #expect(enough.leftovers.first?.keepsUntil == day(2))   // pantry date earlier than opened + 4
    }

    @Test func staplesAndNonPerishablesAreIgnored() {
        let result = plan([meal(0, .dinner, use("cream", 100, .ml), use("rice", 300, .g))],
                          stock: [.init(key: "cream", amount: 0, unit: .ml, useBy: nil, isStaple: true)])
        #expect(result.ingredients.isEmpty)
        #expect(result.leftovers.isEmpty)
    }

    @Test func aRestPastItsDateIsLostAndANewPackIsBought() {
        let result = plan([
            meal(0, .dinner, use("cream", 150, .ml)),
            meal(5, .dinner, use("cream", 200, .ml)),
        ])
        #expect(result.leftovers.count == 2)
        #expect(result.leftovers[0].amount == 100 && result.leftovers[0].keepsUntil == day(4))
        #expect(result.leftovers[1].amount == 50 && result.leftovers[1].lastUsed == day(5))
        #expect(result.ingredients.first?.packsBought == 2)
        #expect(result.score == 70)
    }

    @Test func shortLivedFoodIsBoughtOnTheDay() throws {
        let result = plan([meal(6, .dinner, use("minced meat", 300, .g))])
        let mince = try #require(result.leftovers.first)
        #expect(mince.amount == 200)
        #expect(mince.keepsUntil == day(7))     // opened on day 6, keeps 1 day
    }

    @Test func herbsInSpoons() throws {
        let result = plan([meal(1, .dinner, use("fresh coriander", 2, .tbsp))])
        let coriander = try #require(result.leftovers.first)
        #expect(abs(coriander.amount - (30 - 2 * 14.7868 * 0.27)) < 0.02)
        #expect(LeftoverText.amount(coriander) == "22 g")
    }
}

@MainActor
struct LeftoverSuggesterTests {

    private let cream = LeftoverPlanner.Leftover(key: "cream", name: "cream", amount: 100, unit: .ml,
                                                  lastUsed: day(0), keepsUntil: day(4), fromPurchase: true)
    private let spinach = LeftoverPlanner.Leftover(key: "spinach", name: "spinach", amount: 150, unit: .g,
                                                    lastUsed: day(1), keepsUntil: day(3), fromPurchase: true)

    private func candidate(_ title: String, preference: Double = 0, _ uses: LeftoverPlanner.Use...) -> LeftoverSuggester.Candidate {
        .init(id: UUID(), title: title, uses: uses, preference: preference)
    }

    private var slots: [LeftoverSuggester.Slot] {
        [.init(date: day(0), type: .dinner), .init(date: day(2), type: .lunch), .init(date: day(2), type: .dinner),
         .init(date: day(5), type: .dinner), .init(date: day(2), type: .breakfast)]
    }

    @Test func ranksByLeftoversUsedUpThenTaste() throws {
        let suggestions = LeftoverSuggester.suggest(for: [cream, spinach], candidates: [
            candidate("Cream only", preference: 3, use("cream", 1, .dl)),
            candidate("Both", use("cream", 80, .ml), use("baby spinach", 150, .g)),
            candidate("Half cream", preference: 1, use("cream", 50, .ml)),
            candidate("A splash", use("cream", 1, .tbsp)),          // under a quarter
            candidate("Unrelated", preference: 4, use("rice", 200, .g)),
        ], freeSlots: slots, calendar: calendar, pack: builtIn)

        #expect(suggestions.map(\.title) == ["Both", "Cream only", "Half cream"])
        let both = try #require(suggestions.first)
        #expect(Set(both.uses) == ["cream", "spinach"])
        // After both were last used, before both spoil; dinner first.
        #expect(both.slot == .init(date: day(2), type: .dinner))
        #expect(LeftoverText.slot(both.slot).hasSuffix(" dinner"))
    }

    @Test func noSlotAfterTheDateMeansNoSuggestion() {
        let late = [LeftoverSuggester.Slot(date: day(5), type: .dinner), .init(date: day(0), type: .lunch)]
        #expect(LeftoverSuggester.suggest(for: [cream], candidates: [candidate("Cream", use("cream", 100, .ml))],
                                          freeSlots: late, calendar: calendar, pack: builtIn).isEmpty)
    }

    @Test func openingAnotherPackCountsForLess() {
        let suggestions = LeftoverSuggester.suggest(for: [cream], candidates: [
            candidate("Big", use("cream", 500, .ml)),
            candidate("Exact", use("cream", 100, .ml)),
        ], freeSlots: slots, calendar: calendar, pack: builtIn)
        #expect(suggestions.map(\.title) == ["Exact", "Big"])
    }
}

@MainActor
struct LeftoverReportTests {

    let context: ModelContext

    init() throws {
        let schema = Schema(versionedSchema: CurrentSchema.self)
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true))
        context = ModelContext(container)
    }

    @discardableResult
    private func recipe(_ title: String, servings: Int? = nil, _ ingredients: [(String, Double, KitchenOS.Unit)]) -> Recipe {
        let recipe = Recipe(title: title, ingredients: ingredients.map {
            Ingredient(id: UUID(), name: $0.0, amount: $0.1, unit: $0.2, tags: [])
        })
        recipe.servings = servings
        context.insert(recipe)
        return recipe
    }

    @discardableResult
    private func planned(_ recipe: Recipe, on offset: Int, _ type: MealType = .dinner, people: Int? = nil,
                         extra: Bool = false) -> PlannedMeal {
        let dayModel = Day(date: day(offset))
        context.insert(dayModel)
        let meal = PlannedMeal(type: type, day: dayModel, guestCount: people, recipe: recipe)
        meal.makesExtra = extra
        context.insert(meal)
        return meal
    }

    private func report(preferences: UserPreferences? = nil) -> LeftoverReport {
        LeftoverReport.build(start: now, meals: (try? context.fetch(FetchDescriptor<PlannedMeal>())) ?? [],
                             pantry: PantryStock.items(in: context),
                             recipes: (try? context.fetch(FetchDescriptor<Recipe>())) ?? [],
                             preferences: preferences, now: now, calendar: calendar)
    }

    @Test func servingsAndExtraScaleThePlan() throws {
        let soup = recipe("Soup", servings: 4, [("cream", 200, .ml)])
        planned(soup, on: 0, people: 2)                       // 100 ml
        #expect(report().leftovers.first?.amount == 150)

        let pasta = recipe("Pasta", servings: 2, [("cream", 100, .ml)])
        planned(pasta, on: 1, people: 2, extra: true)         // 200 ml, from the open pack
        let result = report().result
        #expect(result.ingredients.first?.needed == 300)
        #expect(result.leftovers.first?.amount == 200)        // 2 packs − 300
    }

    @Test func suggestionsSkipPlannedAndDietBannedRecipes() throws {
        let gratin = recipe("Gratin", [("cream", 150, .ml)])
        planned(gratin, on: 0)
        recipe("Carbonara", [("cream", 100, .ml), ("bacon", 100, .g)])
        recipe("Mushroom Pasta", [("cream", 100, .ml), ("mushrooms", 200, .g)])
        recipe("Gratin copy", [("Rahm", 1, .dl)])
        let cooked = recipe("Cooked earlier", [("cream", 100, .ml)])
        planned(cooked, on: 0, .lunch).cookedAt = now

        let vegetarian = UserPreferences(dietaryPreferences: .vegetarian)
        context.insert(vegetarian)
        let titles = report(preferences: vegetarian).suggestions.map(\.title)
        #expect(!titles.contains("Carbonara"))
        #expect(!titles.contains("Gratin"))
        #expect(!titles.contains("Cooked earlier"))          // already in this week's plan
        #expect(Set(titles) == ["Mushroom Pasta", "Gratin copy"])
        #expect(report().suggestions.map(\.title).contains("Carbonara"))
        // Monday dinner is taken; Tuesday is the first free slot after it.
        #expect(report().suggestions.first?.slot == .init(date: day(1), type: .dinner))
    }

    @Test func shopThenCookKeepsTheRestVisible() throws {
        let gratin = recipe("Gratin", [("cream", 150, .ml)])
        let meal = planned(gratin, on: 0)
        recipe("Mushroom Pasta", [("cream", 100, .ml)])
        #expect(report().leftovers.first?.amount == 100)

        ShoppingListBuilder.rebuild(for: [meal], in: context)
        let items = try context.fetch(FetchDescriptor<ShoppingItem>())
        items.forEach { $0.isChecked = true }
        ShoppingListBuilder.syncCheckedItems(items, in: context, now: now)
        // Bought: the pack is in the pantry, the rest is still predicted.
        #expect(report().result.score == nil)
        #expect(report().leftovers.map(\.amount) == [100])

        _ = try #require(PantryCooking.cook(meal, in: context, now: now))
        let cream = try #require(PantryStock.items(in: context).first)
        #expect(cream.amount == 100)
        #expect(cream.useBy == day(4))                        // opened today, not the unopened 10 days
        let after = report()
        let leftover = try #require(after.leftovers.first)
        #expect(leftover.inPantry && leftover.amount == 100 && leftover.keepsUntil == day(4))
        #expect(LeftoverText.line(leftover).hasPrefix("100 ml cream in the pantry"))
        #expect(after.suggestions.first?.title == "Mushroom Pasta")
        #expect(after.suggestions.first?.slot == .init(date: day(0), type: .lunch))   // today's free slot
    }

    @Test func wholeUnopenedPacksInThePantryAreNotLeftovers() {
        PantryStock.add(PantryAddition(name: "cream", amount: 500, unit: .ml), in: context, now: now)
        #expect(report().leftovers.isEmpty)
    }

    @Test func checkingOffAPlanRowStocksTheWholePack() throws {
        let item = ShoppingItem(name: "cream", amount: 150, unit: .ml)
        item.fromPlan = true
        context.insert(item)
        item.isChecked = true
        ShoppingListBuilder.syncCheckedItems([item], in: context, now: now)
        let stocked = try #require(PantryStock.items(in: context).first)
        #expect(stocked.amount == 250 && stocked.unit == .ml)

        item.isChecked = false
        ShoppingListBuilder.syncCheckedItems([item], in: context, now: now)
        #expect(PantryStock.items(in: context).isEmpty)
    }
}
