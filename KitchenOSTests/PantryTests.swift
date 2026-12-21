//
//  PantryTests.swift
//  KitchenOSTests
//
//  Pantry stock: merging, expiry defaults, shopping-list subtraction, cooking + undo,
//  receipt parsing (rules, Worker fixture, fallbacks) and the expiry digest.
//

import Foundation
import UIKit
import Testing
import SwiftData
@testable import KitchenOS

@MainActor
struct PantryStockTests {

    let context: ModelContext
    let now: Date
    let calendar = Calendar.current

    init() throws {
        let schema = Schema(versionedSchema: CurrentSchema.self)
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true))
        context = ModelContext(container)
        now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 21, hour: 10))!
    }

    private func pantry() -> [PantryItem] { PantryStock.items(in: context) }

    private func day(_ offset: Int) -> Date {
        calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: now))!
    }

    @discardableResult
    private func add(_ name: String, _ amount: Double, _ unit: KitchenOS.Unit, area: PantryArea? = nil,
                     useBy: Date? = nil, keepDays: Int? = nil, staple: Bool? = nil) -> PantryItem {
        PantryStock.add(PantryAddition(name: name, amount: amount, unit: unit, area: area, useBy: useBy,
                                       keepDays: keepDays, isStaple: staple), in: context, now: now)
    }

    // MARK: Merge

    @Test func mergesSameIngredientAcrossUnitsAndSynonyms() {
        add("cream", 2.5, .dl)
        add("Rahm", 250, .ml)
        let items = pantry()
        #expect(items.count == 1)
        #expect(items[0].unit.dimension == .volume)
        #expect(abs(UnitConverter.toBase(items[0].amount, items[0].unit) - 500) < 0.01)
    }

    @Test func mergesMassIntoKilograms() {
        add("flour", 200, .g)
        add("Mehl", 1, .kg)
        #expect(pantry().count == 1)
        #expect(pantry()[0].amount == 1.2 && pantry()[0].unit == .kg)
    }

    @Test func mergesMassAndVolumeWithDensity() {
        add("butter", 100, .g)
        add("butter", 100, .ml)    // 0.96 g/ml
        #expect(pantry().count == 1)
        #expect(abs(pantry()[0].amount - 196) < 0.01 && pantry()[0].unit == .g)
    }

    @Test func keepsIncompatibleUnitsSeparate() {
        add("onion", 2, .piece)
        add("onion", 500, .g)          // no density or piece weight for onions
        #expect(pantry().count == 2)
    }

    @Test func mergeKeepsTheEarlierUseByAndRefillsAStapleThatRanOut() {
        let first = add("milk", 1, .l, useBy: day(2))
        add("milk", 1, .l, useBy: day(9))
        #expect(first.useBy == day(2))

        let salt = add("salt", 1, .kg)
        salt.isOut = true
        add("salt", 500, .g)
        #expect(salt.isOut == false && salt.amount == 500 && salt.unit == .g)
    }

    // MARK: Expiry defaults

    @Test func newItemsGetCategoryAreaAndUseBy() {
        let milk = add("milk", 1, .l)
        #expect(milk.category == .diary && milk.area == .fridge && milk.useBy == day(7))

        let chicken = add("Pouletbrust", 300, .g)
        #expect(chicken.category == .meat && chicken.useBy == day(3))

        let bread = add("Zopf", 1, .piece)
        #expect(bread.useBy == day(4))

        let rice = add("rice", 1, .kg)
        #expect(rice.area == .cupboard && rice.useBy == day(365))

        let salt = add("salt", 1, .kg)
        #expect(salt.isStaple && salt.area == .spices && salt.useBy == day(730))

        let peas = add("peas", 500, .g, area: .freezer)
        #expect(peas.useBy == day(90))
    }

    @Test func receiptKeepDaysOverrideAndUserDateWins() {
        #expect(add("cream", 2, .dl, keepDays: 12).useBy == day(12))
        #expect(add("yogurt", 1, .piece, keepDays: 0).useBy == day(7))     // 0 = unknown → default
        #expect(add("cheese", 200, .g, useBy: day(30), keepDays: 12).useBy == day(30))
    }

    @Test func defaultKeepDaysTable() {
        #expect(PantryExpiry.defaultKeepDays(category: .diary, area: .fridge) == 7)
        #expect(PantryExpiry.defaultKeepDays(category: .seaFood, area: .fridge) == 3)
        #expect(PantryExpiry.defaultKeepDays(category: .produce, area: .fridge) == 5)
        #expect(PantryExpiry.defaultKeepDays(category: .bakery, area: .cupboard) == 4)
        #expect(PantryExpiry.defaultKeepDays(category: .meat, area: .freezer) == 90)
        #expect(PantryExpiry.defaultKeepDays(category: nil, area: .cupboard) == 365)
        #expect(PantryExpiry.defaultKeepDays(category: nil, area: .spices) == 730)
    }

    @Test func useSoonListsWhatExpiresWithinThreeDays() {
        add("a", 1, .piece, useBy: day(5))
        add("b", 1, .piece, useBy: day(3))
        add("c", 1, .piece, useBy: day(-1))
        add("d", 1, .piece, useBy: day(1))
        #expect(PantryStock.useSoon(pantry(), now: now).map(\.name) == ["c", "d", "b"])
    }

    // MARK: Ran out

    @Test func markOutMovesToTheShoppingListAndKeepsStaples() {
        let cream = add("cream", 2, .dl)
        let oil = add("olive oil", 1, .l)
        PantryService.shared.markOut(cream, in: context)
        PantryService.shared.markOut(oil, in: context)

        #expect(pantry().map(\.name) == ["olive oil"])
        #expect(oil.isOut)
        let shopping = (try? context.fetch(FetchDescriptor<ShoppingItem>())) ?? []
        #expect(Set(shopping.map(\.name)) == ["cream", "olive oil"])
        #expect(shopping.first { $0.name == "cream" }?.amount == 2)
    }

    // MARK: Shopping list

    private func need(_ name: String, _ amount: Double, _ unit: KitchenOS.Unit) -> ShoppingListBuilder.Need {
        .init(name: name, amount: amount, unit: unit)
    }

    @Test func subtractsFullPartialIncompatibleAndStaples() {
        let stock = [
            StockEntry(key: "cream", amount: 2, unit: .dl),
            StockEntry(key: "cheese", amount: 300, unit: .g),
            StockEntry(key: "onion", amount: 500, unit: .g),
            StockEntry(key: "salt", amount: 0, unit: .g, isStaple: true),
            StockEntry(key: "oil", amount: 1, unit: .l, isStaple: true, isOut: true),
        ]
        let lines = ShoppingListBuilder.subtract([
            need("cream", 500, .ml),
            need("cheese", 200, .g),
            need("onions", 2, .piece),
            need("salt", 1, .tsp),
            need("oil", 2, .tbsp),
            need("water", 1, .l),
            need("leek", 1, .piece),
        ], stock: stock)

        #expect(lines[0] == .init(name: "cream", amount: 300, unit: .ml, coveredByPantry: false))
        #expect(lines[1].coveredByPantry && lines[1].amount == 200)
        #expect(lines[2] == .init(name: "onions", amount: 2, unit: .piece, coveredByPantry: false))
        #expect(lines[3].coveredByPantry)
        #expect(!lines[4].coveredByPantry && lines[4].amount == 2)
        #expect(lines[5].coveredByPantry)
        #expect(!lines[6].coveredByPantry)
    }

    @Test func needsMergePerCompatibleUnit() {
        var needs: [ShoppingListBuilder.Need] = []
        for n in [need("onion", 2, .piece), need("onions", 100, .g), need("Zwiebeln", 200, .g)] {
            ShoppingListBuilder.add(n, to: &needs)
        }
        #expect(needs.count == 2)
        #expect(needs[1].amount == 300 && needs[1].unit == .g)
    }

    @Test func manualAddsDontMergeIntoPlanRows() {
        let planRow = ShoppingItem(name: "cream", amount: 2, unit: .dl)
        planRow.fromPlan = true
        planRow.coveredByPantry = true
        context.insert(planRow)
        let manual = ShoppingListAggregator.add(name: "cream", amount: 1, unit: .dl, to: context)
        #expect(manual !== planRow && planRow.amount == 2)
        #expect(ShoppingListAggregator.consolidate(in: context) == 0)
    }

    @Test func aRoundingDustRemainderCountsAsCovered() {
        let lines = ShoppingListBuilder.subtract([need("cream", 200.001, .ml)],
                                                 stock: [StockEntry(key: "cream", amount: 2, unit: .dl)])
        #expect(lines[0].coveredByPantry)
    }

    @Test func stockIsUsedOnlyOnce() {
        let lines = ShoppingListBuilder.subtract(
            [need("cream", 3, .dl), need("cream", 300, .ml)],
            stock: [StockEntry(key: "cream", amount: 400, unit: .ml)]
        )
        #expect(lines[0].coveredByPantry)
        #expect(lines[1] == .init(name: "cream", amount: 200, unit: .ml, coveredByPantry: false))
    }

    @Test func subtractsAcrossMassAndVolumeWithDensity() {
        let lines = ShoppingListBuilder.subtract([need("flour", 500, .g)],
                                                 stock: [StockEntry(key: "flour", amount: 500, unit: .ml)])
        #expect(!lines[0].coveredByPantry)
        #expect(abs(lines[0].amount - 235) < 0.01)    // 500 ml × 0.53 g/ml = 265 g at home
    }

    private func meal(on offset: Int, _ ingredients: [(String, Double, KitchenOS.Unit)], type: MealType = .dinner) -> PlannedMeal {
        let recipe = Recipe(title: "R\(offset)\(type)", ingredients: ingredients.map {
            Ingredient(id: UUID(), name: $0.0, amount: $0.1, unit: $0.2, tags: [])
        })
        context.insert(recipe)
        let dayModel = Day(date: day(offset))
        context.insert(dayModel)
        let meal = PlannedMeal(type: type, day: dayModel, recipe: recipe)
        context.insert(meal)
        return meal
    }

    @Test func rebuildFromPlanIsIdempotentAndKeepsManualItems() {
        _ = meal(on: 0, [("cream", 2, .dl), ("onion", 2, .piece)])
        _ = meal(on: 2, [("cream", 100, .ml), ("pasta", 500, .g)], type: .lunch)
        let cooked = meal(on: 1, [("leek", 3, .piece)])
        cooked.cookedAt = now
        _ = meal(on: 9, [("tofu", 1, .pack)])     // outside the week
        add("pasta", 1, .kg)
        ShoppingListAggregator.add(name: "coffee", amount: 1, unit: .pack, to: context)

        let meals = ShoppingListBuilder.plannedMeals(from: now, in: context)
        #expect(meals.count == 2)
        let summary = ShoppingListBuilder.rebuild(for: meals, in: context)
        _ = ShoppingListBuilder.rebuild(for: meals, in: context)

        let items = (try? context.fetch(FetchDescriptor<ShoppingItem>())) ?? []
        #expect(summary == .init(toBuy: 2, atHome: 1))
        #expect(items.count == 4)
        #expect(items.contains { $0.name == "coffee" && !$0.fromPlan })
        let cream = items.first { $0.name == "cream" }
        #expect(cream.map { abs(UnitConverter.toBase($0.amount, $0.unit) - 300) < 0.01 } == true)
        #expect(items.first { $0.name == "pasta" }?.coveredByPantry == true)
        #expect(!items.contains { $0.name == "leek" || $0.name == "tofu" })
    }

    @Test func checkingOffAddsToPantryOnceAndUncheckingTakesItBack() {
        let item = ShoppingListAggregator.add(name: "spinach", amount: 200, unit: .g, to: context)
        item.isChecked = true
        ShoppingListBuilder.syncCheckedItems([item], in: context, now: now)
        ShoppingListBuilder.syncCheckedItems([item], in: context, now: now)
        #expect(pantry().count == 1 && pantry()[0].amount == 200 && pantry()[0].source == .shopping)

        item.isChecked = false
        ShoppingListBuilder.syncCheckedItems([item], in: context, now: now)
        #expect(pantry().isEmpty && item.pantryAddedAt == nil)

        item.isChecked = true
        ShoppingListBuilder.syncCheckedItems([item], in: context, now: now)
        #expect(pantry().count == 1 && pantry()[0].amount == 200)
    }

    @Test func coveredItemsDontGoIntoThePantryWhenChecked() {
        let item = ShoppingItem(name: "pasta", amount: 500, unit: .g)
        item.coveredByPantry = true
        item.isChecked = true
        context.insert(item)
        ShoppingListBuilder.syncCheckedItems([item], in: context, now: now)
        #expect(pantry().isEmpty)
    }

    // MARK: Cooking

    @Test func cookDeductsSkipsStaplesAndUndoRestoresExactly() throws {
        let cream = add("cream", 500, .ml, useBy: day(4))
        let onion = add("onion", 2, .piece)
        let salt = add("salt", 1, .kg)
        let onionSnapshot = PantryItemSnapshot(onion)
        let meal = meal(on: 0, [("Rahm", 2, .dl), ("onions", 2, .piece), ("salt", 1, .tsp), ("pepper", 1, .tsp)])

        let record = try #require(PantryCooking.cook(meal, in: context, now: now))
        #expect(record.summary == "Used 2 dl Rahm, 2 onions")
        #expect(cream.amount == 300 && cream.unit == .ml)
        #expect(salt.amount == 1)
        #expect(!pantry().contains { $0.name == "onion" })      // reached zero → removed
        #expect(meal.cookedAt == now)

        #expect(PantryCooking.cook(meal, in: context, now: now) == nil)    // no double deduction
        #expect(cream.amount == 300)

        PantryCooking.undo(record, in: context)
        #expect(cream.amount == 500 && cream.useBy == day(4))
        let restored = try #require(pantry().first { $0.name == "onion" })
        #expect(PantryItemSnapshot(restored) == onionSnapshot)
        #expect(meal.cookedAt == nil)
        #expect(PantryCooking.cook(meal, in: context, now: now) != nil)    // can cook again after undo
    }

    @Test func undoAfterTheMealWasDeletedRestoresStockWithoutTouchingTheMeal() throws {
        let cream = add("cream", 500, .ml)
        let meal = meal(on: 0, [("cream", 2, .dl)])
        try context.save()
        let record = try #require(PantryCooking.cook(meal, in: context, now: now))
        context.delete(meal)
        try context.save()

        PantryCooking.undo(record, in: context)
        #expect(cream.amount == 500)
        #expect(try context.fetch(FetchDescriptor<PlannedMeal>()).isEmpty)
    }

    @Test func deletingTheCookedMealClearsItsUndo() throws {
        add("cream", 500, .ml)
        let cooked = meal(on: 0, [("cream", 2, .dl)])
        let other = meal(on: 1, [("cream", 1, .dl)])
        let service = PantryService.shared
        _ = try #require(service.cook(cooked, in: context))
        service.mealWillBeDeleted(other)
        #expect(service.lastCook != nil)
        service.mealWillBeDeleted(cooked)
        #expect(service.lastCook == nil)
    }

    @Test func cookUsesSoonestFirstAndNeverGoesBelowZero() throws {
        let older = PantryItem(name: "milk", amount: 2, unit: .dl, area: .fridge, useBy: day(1))
        let newer = PantryItem(name: "milk", amount: 1, unit: .l, area: .fridge, useBy: day(8))
        context.insert(older)
        context.insert(newer)

        _ = try #require(PantryCooking.cook(meal(on: 0, [("milk", 1.1, .l)]), in: context, now: now))
        #expect(pantry().count == 1)
        #expect(pantry().first === newer)
        #expect(abs(UnitConverter.toBase(newer.amount, newer.unit) - 100) < 0.01)

        let record = try #require(PantryCooking.cook(meal(on: 1, [("milk", 5, .l), ("eggs", 3, .piece)]), in: context, now: now))
        #expect(pantry().isEmpty)
        #expect(record.used.count == 1)
        #expect(abs(record.used[0].amount - 0.1) < 0.001 && record.used[0].unit == .l)
    }

    @Test func smallRemaindersAreKeptInAReadableUnit() throws {
        let rice = add("rice", 1, .kg)
        let milk = add("milk", 1, .l)
        _ = try #require(PantryCooking.cook(meal(on: 0, [("rice", 996, .g), ("milk", 1, .tsp)]), in: context, now: now))
        #expect(rice.amount == 4 && rice.unit == .g)
        #expect(abs(UnitConverter.toBase(milk.amount, milk.unit) - 995.07) < 0.01)
    }

    @Test func serviceOnlyCooksHomeCookedRecipeMeals() {
        let custom = PlannedMeal(type: .dinner, title: "Pizza night", cookingType: .takeOut)
        context.insert(custom)
        #expect(!PantryService.shared.canCook(custom))
        #expect(PantryService.shared.cook(custom, in: context) == nil)
    }

    // MARK: Pack-size conversions (shopping, pantry and cooking agree)

    @Test func cookingDeductsSpoonsFromATubeInGrams() throws {
        let paste = add("tomato paste", 200, .g)
        let record = try #require(PantryCooking.cook(meal(on: 0, [("Tomatenmark", 2, .tbsp)]), in: context, now: now))
        #expect(record.used.count == 1)
        #expect(paste.unit == .g && abs(paste.amount - (200 - 2 * 14.7868 * 1.1)) < 0.02)
    }

    @Test func aPieceOfHerbsIsTheBunchInGrams() throws {
        add("parsley", 30, .g)
        #expect(ShoppingListBuilder.subtract([need("parsley", 1, .piece)], stock: pantry().map(StockEntry.init))[0].coveredByPantry)
        _ = try #require(PantryCooking.cook(meal(on: 0, [("Petersilie", 1, .piece)]), in: context, now: now))
        #expect(pantry().isEmpty)
    }

    @Test func creamInGramsAndMillilitresMergesAndDeducts() throws {
        add("cream", 250, .ml)
        add("Rahm", 200, .g)
        #expect(pantry().count == 1)
        let cream = pantry()[0]
        let lines = ShoppingListBuilder.subtract([need("cream", 400, .g)], stock: [StockEntry(cream)])
        #expect(lines[0].coveredByPantry)
        _ = try #require(PantryCooking.cook(meal(on: 0, [("cream", 100, .g)]), in: context, now: now))
        #expect(abs(UnitConverter.toBase(cream.amount, cream.unit) - 350) < 0.01)
    }

    @Test func eggPacksAndPiecesAreOneStock() {
        add("egg", 6, .piece)
        add("eggs", 1, .pack)
        #expect(pantry().count == 1 && pantry()[0].amount == 12 && pantry()[0].unit == .piece)
    }

    @Test func shopCookAndNextWeeksListAgree() throws {
        let first = meal(on: 0, [("tomato paste", 2, .tbsp), ("parsley", 1, .piece)])
        ShoppingListBuilder.rebuild(for: [first], in: context)
        let rows = (try? context.fetch(FetchDescriptor<ShoppingItem>())) ?? []
        #expect(rows.count == 2 && rows.allSatisfy { !$0.coveredByPantry })
        rows.forEach { $0.isChecked = true }
        ShoppingListBuilder.syncCheckedItems(rows, in: context, now: now)
        #expect(pantry().first { $0.normalizedName == "tomato paste" }?.amount == 200)

        _ = try #require(PantryCooking.cook(first, in: context, now: now))
        let paste = try #require(pantry().first { $0.normalizedName == "tomato paste" })
        #expect(paste.amount < 170)
        #expect(!pantry().contains { $0.normalizedName == "parsley" })

        rows.forEach(context.delete)
        let next = meal(on: 7, [("tomato paste", 2, .tbsp)])
        let summary = ShoppingListBuilder.rebuild(for: [next], in: context)
        #expect(summary == .init(toBuy: 0, atHome: 1))
    }

    // MARK: Expiry digest

    @Test func digestFiresTheMorningBeforeExpiry() throws {
        let entries: [(name: String, useBy: Date)] = [("cream", day(2)), ("spinach", day(2)), ("milk", day(1)), ("rice", day(40))]
        let digests = ExpiryDigest.plan(entries, now: now, days: 7)
        // Today's 08:00 is past (10:00), so milk (tomorrow) has no slot left.
        #expect(digests.count == 1)
        let first = try #require(digests.first)
        #expect(first.fireDate == calendar.date(bySettingHour: 8, minute: 0, second: 0, of: day(1)))
        #expect(first.body == "cream, spinach expire tomorrow.")
        #expect(first.id.hasPrefix(ExpiryDigest.idPrefix))
    }
}

// MARK: - Receipts

@MainActor
struct ReceiptParsingTests {

    private func names(_ candidates: [ReceiptCandidate]) -> [String] { candidates.map(\.name) }

    @Test func migrosReceipt() throws {
        let lines = [
            "MIGROS",
            "Genossenschaft Migros Zürich",
            "M-Classic Vollmilch 1l 1.60 A",
            "M-Budget Rahm 2.5dl 1.95",
            "Bio Eier 6 Stk 5.20",
            "Rüebli 1kg 2.50",
            "2 x 2.50 5.00",
            "Gruyère AOP 250g 6.90",
            "Tragtasche 0.30",
            "Aktion -0.50",
            "TOTAL CHF 18.75",
            "Karte 18.75",
            "MWST 2.6% 0.47",
            "21.12.26 18:04 Kasse 12",
        ]
        let result = ReceiptTextParser.parse(lines: lines)
        #expect(names(result) == ["vollmilch", "rahm", "eier", "rüebli", "gruyère aop", "tragtasche", "aktion"])

        let milk = result[0], cream = result[1], eggs = result[2], carrots = result[3], cheese = result[4]
        #expect(milk.amount == 1 && milk.unit == .l && milk.area == .fridge && milk.isSelected)
        #expect(cream.amount == 2.5 && cream.unit == .dl)
        #expect(eggs.amount == 6 && eggs.unit == .piece)
        #expect(carrots.amount == 2 && carrots.unit == .kg && carrots.sourceLine.contains("2 x 2.50"))
        #expect(cheese.amount == 250 && cheese.unit == .g && cheese.area == .fridge)
        #expect(result[5].isFood == false && result[5].isSelected == false)
        #expect(result[6].isFood == false)
    }

    @Test func coopReceiptWithQuantityColumns() {
        let lines = [
            "Coop City Bern",
            "Artikel Menge Preis Total",
            "Naturaplan Bio Vollmilch 1l 2 1.95 3.90",
            "Prix Garantie Spaghetti 500g 1 0.95 0.95",
            "Betty Bossi Salat 3.50",
            "Hackfleisch Rind 400g 1 7.95 7.95",
            "Rabatt 0.90-",
            "Total CHF 16.30",
            "TWINT 16.30",
        ]
        let result = ReceiptTextParser.parse(lines: lines)
        #expect(names(result) == ["vollmilch", "spaghetti", "salat", "hackfleisch rind", "rabatt"])
        #expect(result[0].amount == 2 && result[0].unit == .l)
        #expect(result[1].amount == 500 && result[1].unit == .g && result[1].area == .cupboard)
        #expect(result[2].amount == 1 && result[2].unit == .piece)
        #expect(result[3].area == .fridge)
        #expect(!result[4].isFood)
    }

    @Test func germanReceiptWithWeightLineAndDeposit() {
        let lines = [
            "REWE Markt GmbH",
            "Vollmilch 3,5% 1L 1,09 B",
            "Bananen 1,29 B",
            "0,834 kg x 1,49 EUR/kg",
            "Pfand 0,25 A",
            "Gouda jung 400g 2,79 B",
            "SUMME EUR 5,42",
            "Geg. Bar EUR 10,00",
        ]
        let result = ReceiptTextParser.parse(lines: lines)
        #expect(names(result) == ["vollmilch", "bananen", "pfand", "gouda jung"])
        #expect(result[0].amount == 1 && result[0].unit == .l)
        #expect(result[1].amount == 0.834 && result[1].unit == .kg && result[1].area == .fridge)
        #expect(!result[2].isFood)
        #expect(result[3].amount == 400 && result[3].unit == .g)
    }

    @Test func pricesOnTheirOwnLines() {
        let lines = ["M-Budget Rahm 2.5dl", "1.95", "Bio Eier 6 Stk", "5.20", "TOTAL", "7.15"]
        let result = ReceiptTextParser.parse(lines: lines)
        #expect(names(result) == ["rahm", "eier"])
        #expect(result[1].amount == 6)
    }

    @Test func groupsOCRFragmentsIntoRows() {
        typealias F = TextRecognizer.TextFragment
        let rows = TextRecognizer.groupRows([
            F(text: "1.95", minX: 0.8, minY: 0.80, maxY: 0.83),
            F(text: "M-Budget Rahm 2.5dl", minX: 0.1, minY: 0.805, maxY: 0.83),
            F(text: "Bio Eier 6 Stk", minX: 0.1, minY: 0.76, maxY: 0.79),
            F(text: "5.20", minX: 0.8, minY: 0.761, maxY: 0.788),
            F(text: "MIGROS", minX: 0.4, minY: 0.9, maxY: 0.95),
        ])
        #expect(rows == ["MIGROS", "M-Budget Rahm 2.5dl 1.95", "Bio Eier 6 Stk 5.20"])
    }

    /// Real Vision OCR on a rendered two-column receipt: rows must come back joined.
    @Test func ocrOfARenderedReceiptKeepsNameAndPriceOnOneRow() async throws {
        let rows: [(String, String)] = [("M-Budget Rahm 2.5dl", "1.95"), ("Bio Eier 6 Stk", "5.20"),
                                        ("Gruyere AOP 250g", "6.90"), ("TOTAL CHF", "14.05")]
        let size = CGSize(width: 900, height: 120 + rows.count * 70)
        let image = UIGraphicsImageRenderer(size: size).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            let font = UIFont.monospacedSystemFont(ofSize: 40, weight: .regular)
            let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: UIColor.black]
            for (index, row) in rows.enumerated() {
                let y = 60 + CGFloat(index) * 70
                (row.0 as NSString).draw(at: CGPoint(x: 40, y: y), withAttributes: attributes)
                (row.1 as NSString).draw(at: CGPoint(x: 720, y: y), withAttributes: attributes)
            }
        }
        let lines = try await TextRecognizer.receiptRows(in: image)
        #expect(lines.count == rows.count)
        let candidates = ReceiptTextParser.parse(lines: lines)
        #expect(candidates.map(\.name) == ["rahm", "eier", "gruyere aop"])
    }

    // MARK: Worker response

    static let workerFixture = """
    { "items": [
      { "name": "cream", "amount": 2.5, "unit": "dl", "area": "fridge", "keepsDays": 10, "isFood": true,
        "sourceLine": "M-Bud Rahm 2.5dl 1.95" },
      { "name": "egg", "amount": 6, "unit": "piece", "area": "fridge", "keepsDays": 21, "isFood": true,
        "sourceLine": "Bio Eier 6 Stk 5.20" },
      { "name": "peas", "amount": 500, "unit": "g", "area": "freezer", "keepsDays": 0, "isFood": true,
        "sourceLine": "TK Erbsen 500g 2.95" },
      { "name": "mystery", "amount": 1, "unit": "bunch", "area": "garage", "isFood": true, "sourceLine": "?" },
      { "name": "bag", "amount": 1, "unit": "piece", "area": "cupboard", "keepsDays": 365, "isFood": false,
        "sourceLine": "Tragtasche 0.30" }
    ] }
    """

    @Test func decodesWorkerResponseIntoCandidates() throws {
        let response = try MealOSAPIJSON.decoder().decode(ReceiptParseResponse.self, from: Data(Self.workerFixture.utf8))
        let candidates = response.items.map(ReceiptCandidate.init)
        #expect(candidates.map(\.name) == ["cream", "egg", "peas", "mystery", "bag"])
        #expect(candidates[0].unit == .dl && candidates[0].keepsDays == 10 && candidates[0].isSelected)
        #expect(candidates[2].area == .freezer && candidates[2].keepsDays == nil)
        #expect(candidates[3].unit == .piece && candidates[3].area == .cupboard)
        #expect(!candidates[4].isSelected)
    }

    @Test func committingCandidatesUsesReceiptShelfLife() throws {
        let schema = Schema(versionedSchema: CurrentSchema.self)
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true))
        let context = ModelContext(container)
        let response = try MealOSAPIJSON.decoder().decode(ReceiptParseResponse.self, from: Data(Self.workerFixture.utf8))
        var candidates = response.items.map(ReceiptCandidate.init)
        candidates[1].isSelected = false

        let added = PantryService.shared.commit(candidates, in: context)
        let items = PantryStock.items(in: context)
        #expect(added == 3)
        #expect(Set(items.map(\.name)) == ["cream", "peas", "mystery"])
        let cream = try #require(items.first { $0.name == "cream" })
        #expect(cream.source == .receipt && cream.area == .fridge)
        let expected = PantryExpiry.useBy(addedAt: cream.addedAt, keepDays: 10)
        #expect(cream.useBy == expected)
        let peas = try #require(items.first { $0.name == "peas" })
        #expect(peas.useBy == PantryExpiry.useBy(addedAt: peas.addedAt, keepDays: 90))
    }

    // MARK: Fallbacks

    private let lines = ["M-Budget Rahm 2.5dl 1.95", "TOTAL 1.95"]

    @Test func usesTheCloudWhenItAnswers() async {
        let result = await ReceiptIngest.run(lines: lines, cloud: { _ in
            [ReceiptItem(name: "cream", amount: 2.5, unit: "dl", area: .fridge, keepsDays: 10, isFood: true, sourceLine: "x")]
        }, onDevice: nil)
        #expect(result.source == .cloud && result.candidates.map(\.name) == ["cream"] && result.notice == nil)
    }

    @Test func quotaExceededFallsBackToRulesWithANotice() async {
        let quota = QuotaExceeded(kind: "receipt", plan: "free", quota: 3, used: 3, resetsAt: nil)
        let result = await ReceiptIngest.run(lines: lines, cloud: { _ in throw MealOSAPIError.quotaExceeded(quota) }, onDevice: nil)
        #expect(result.source == .rules)
        #expect(result.candidates.map(\.name) == ["rahm"])
        #expect(result.notice?.contains("receipt scans") == true)
    }

    @Test func offlineFallsBackToTheOnDeviceModel() async {
        let result = await ReceiptIngest.run(
            lines: lines,
            cloud: { _ in throw MealOSAPIError.network(.notConnectedToInternet) },
            onDevice: { _ in [ReceiptCandidate(name: "cream", amount: 2.5, unit: .dl, area: .fridge)] }
        )
        #expect(result.source == .onDevice && result.notice != nil)
    }

    @Test func serverErrorAndEmptyModelFallBackToRulesSilently() async {
        let result = await ReceiptIngest.run(
            lines: lines,
            cloud: { _ in throw MealOSAPIError.server(status: 400, code: "bad_request", message: "x") },
            onDevice: { _ in [] }
        )
        #expect(result.source == .rules && result.notice == nil && result.candidates.count == 1)
    }
}

/// One real receipt through PantryService → Worker. Runs only with the dev bypass set
/// (spends one of the month's receipt scans).
@Suite(.enabled(if: ProcessInfo.processInfo.environment["MEALOS_DEV_BYPASS"] != nil))
@MainActor
struct LivePantryReceiptTests {
    @Test func parsesASwissReceiptThroughTheService() async {
        let result = await PantryService.shared.ingestReceipt(lines: [
            "MIGROS", "M-Classic Vollmilch 1l 1.60", "M-Budget Rahm 2.5dl 1.95", "Bio Eier 6 Stk 5.20",
            "Rüebli 1kg 2.50", "2 x 2.50 5.00", "Tragtasche 0.30", "TOTAL CHF 11.55",
        ])
        print("LIVE pantry receipt (\(result.source)): " + result.candidates.map {
            "\($0.name) \($0.amount) \($0.unit.rawValue) \($0.area.rawValue) keeps=\($0.keepsDays ?? -1) food=\($0.isFood)"
        }.joined(separator: "; "))
        #expect(result.source == .cloud)
        #expect(result.candidates.contains { $0.isFood && $0.area == .fridge })
        #expect(result.candidates.contains { !$0.isFood && !$0.isSelected })
    }
}
