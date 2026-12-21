//
//  SampleData.swift
//  KitchenOS
//
//  DEBUG-only: `-seedSampleData` fills an empty library with a week of meals, a
//  shopping list and pantry stock so screens can be checked in the simulator.
//  `-debugTab <calendar|recipes|shopping|pantry|dashboard|store>` picks the first screen.
//

#if DEBUG
import Foundation
import SwiftData

enum SampleData {
    static var isRequested: Bool { ProcessInfo.processInfo.arguments.contains("-seedSampleData") }

    static var initialItem: NavigationItem? {
        guard let raw = UserDefaults.standard.string(forKey: "debugTab") else { return nil }
        let names: [String: NavigationItem] = ["dashboard": .dashboard, "calendar": .calendar, "recipes": .recipes,
                                               "shopping": .shopping, "store": .store, "pantry": .pantry]
        return names[raw]
    }

    @MainActor
    static func seedIfRequested(in context: ModelContext) {
        guard isRequested, ((try? context.fetchCount(FetchDescriptor<Recipe>())) ?? 0) == 0 else { return }
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())

        func recipe(_ title: String, minutes: Int, servings: Int, type: FoodType = .mainDish, _ ingredients: [(String, Double, Unit, Category)]) -> Recipe {
            let r = Recipe(title: title, summary: "A reliable favourite for busy weeknights.", instructions: steps(title), type: type, prepTime: PreparationTime(prepTime: minutes / 3, cookingTime: minutes - minutes / 3))
            r.servings = servings
            r.ingredients = ingredients.map { Ingredient(id: UUID(), name: $0.0, amount: $0.1, unit: $0.2, category: $0.3, tags: []) }
            context.insert(r)
            return r
        }
        func steps(_ title: String) -> String {
            """
            Prepare and measure all ingredients before you start.
            Heat a large pan over medium heat and add a splash of oil.
            Cook the main ingredients for 8 to 10 minutes, stirring now and then, until golden.
            Season with salt and pepper, taste, and adjust.
            Serve warm, straight from the pan.
            """
        }
        let porridge = recipe("Overnight Oats with Berries", minutes: 10, servings: 2, type: .snack, [("Rolled oats", 100, .g, .breadsAndCerials), ("Milk", 3, .dl, .diary), ("Blueberries", 150, .g, .produce)])
        let salad = recipe("Greek Salad with Feta", minutes: 15, servings: 2, type: .salad, [("Cucumber", 1, .piece, .produce), ("Tomato", 4, .piece, .produce), ("Feta", 200, .g, .diary)])
        let pasta = recipe("Spaghetti alla Puttanesca", minutes: 30, servings: 4, [("Spaghetti", 400, .g, .pastaRiceAndBeans), ("Canned tomatoes", 400, .g, .cannedFoodsAndSoups), ("Olives", 100, .g, .food)])
        let curry = recipe("Chickpea Coconut Curry", minutes: 40, servings: 4, type: .soup, [("Chickpeas", 400, .g, .cannedFoodsAndSoups), ("Coconut milk", 400, .ml, .food), ("Spinach", 200, .g, .produce)])
        let salmon = recipe("Baked Salmon with Potatoes", minutes: 45, servings: 2, [("Salmon fillet", 300, .g, .seaFood), ("Potatoes", 600, .g, .produce), ("Lemon", 1, .piece, .produce)])
        let tacos = recipe("Black Bean Tacos", minutes: 25, servings: 4, [("Tortillas", 8, .piece, .bakery), ("Black beans", 400, .g, .cannedFoodsAndSoups), ("Avocado", 2, .piece, .produce)])

        let limone = recipe("Pasta al Limone", minutes: 20, servings: 4, [("Spaghetti", 400, .g, .pastaRiceAndBeans), ("Lemon", 2, .piece, .produce), ("Parmesan", 80, .g, .diary)])
        _ = recipe("Lemon Cheesecake", minutes: 60, servings: 8, type: .desert, [("Cream cheese", 400, .g, .diary), ("Lemon", 2, .piece, .produce), ("Digestive biscuits", 200, .g, .bakery)])
        _ = recipe("Garlic Bread", minutes: 15, servings: 4, type: .side, [("Baguette", 1, .piece, .bakery), ("Butter", 80, .g, .diary), ("Garlic", 4, .piece, .produce)])
        _ = recipe("Bruschetta", minutes: 15, servings: 4, type: .starter, [("Tomato", 4, .piece, .produce), ("Baguette", 1, .piece, .bakery), ("Basil", 1, .pack, .produce)])

        // (day offset, [(slot, recipe or custom title, cooking type)])
        let plan: [(Int, [(MealType, Recipe?, String?, CookingType)])] = [
            (-9, [(.dinner, limone, nil, .homeCooked)]),
            (-6, [(.dinner, limone, nil, .homeCooked)]),
            (-4, [(.dinner, salmon, nil, .homeCooked)]),
            (-3, [(.dinner, tacos, nil, .homeCooked)]),
            (-2, [(.dinner, curry, nil, .homeCooked)]),
            (-1, [(.dinner, pasta, nil, .homeCooked)]),
            (0, [(.breakfast, porridge, nil, .homeCooked), (.lunch, salad, nil, .homeCooked), (.dinner, curry, nil, .homeCooked)]),
            (1, [(.lunch, nil, "Leftovers", .leftovers), (.dinner, salmon, nil, .homeCooked), (.snack, nil, "Apple and nuts", .homeCooked)]),
            (2, [(.breakfast, porridge, nil, .homeCooked), (.dinner, nil, "Dinner at Luigi's", .eatingOut)]),
            (3, [(.lunch, salad, nil, .homeCooked), (.dinner, tacos, nil, .homeCooked)]),
            (5, [(.dinner, pasta, nil, .homeCooked)]),
        ]
        for (offset, meals) in plan {
            guard let date = cal.date(byAdding: .day, value: offset, to: today) else { continue }
            let day = Day(date: date)
            context.insert(day)
            for (slot, recipe, title, cooking) in meals {
                let meal = PlannedMeal(type: slot, day: day, title: title, recipe: recipe, cookingType: cooking)
                if recipe != nil, slot == .dinner, offset == 0 { meal.guestCount = 4; meal.makesExtra = true }
                day.plannedMeals?.append(meal)
            }
        }

        // Household: Mia's last 👍 was six days ago (Pasta al Limone, twice).
        let me = HouseholdMember(id: HouseholdMember.meID, name: "Me", color: .blue, isMe: true)
        let mia = HouseholdMember(name: "Mia", emoji: "🦊", color: .orange, sortOrder: 1)
        let leo = HouseholdMember(name: "Leo", color: .green, sortOrder: 2)
        [me, mia, leo].forEach(context.insert)
        let votes: [(Int, [(HouseholdMember, Int)])] = [
            (-9, [(mia, 1), (me, 1)]), (-6, [(mia, 1), (leo, -1)]), (-4, [(mia, -1), (me, 1), (leo, 1)]),
            (-3, [(mia, -1), (leo, 1), (me, 1)]), (-2, [(leo, 1), (me, -1)]), (-1, [(mia, -1), (leo, 1), (me, 1)]),
        ]
        let days = (try? context.fetch(FetchDescriptor<Day>())) ?? []
        for (offset, entries) in votes {
            guard let date = cal.date(byAdding: .day, value: offset, to: today),
                  let meal = days.first(where: { cal.isDate($0.date, inSameDayAs: date) })?.meal(for: .dinner) else { continue }
            for (member, value) in entries { HouseholdStore.setVote(value, member: member.id, on: meal, in: context) }
        }

        let list: [(String, Double, Unit, Bool, Bool)] = [
            ("Spinach", 200, .g, false, false), ("Cucumber", 1, .piece, true, false), ("Tomato", 4, .piece, false, false),
            ("Blueberries", 150, .g, false, false), ("Feta", 200, .g, false, false), ("Milk", 3, .dl, true, false),
            ("Salmon fillet", 300, .g, false, false), ("Chickpeas", 400, .g, false, false), ("Coconut milk", 400, .ml, false, false),
            ("Tortillas", 8, .piece, false, false), ("Avocado", 2, .piece, false, false), ("Spaghetti", 400, .g, false, true),
            ("Olive oil", 1, .l, false, true), ("Salt", 1, .pack, false, true),
        ]
        for (name, amount, unit, checked, home) in list {
            let item = ShoppingItem(name: name, amount: amount, unit: unit)
            item.fromPlan = true
            item.isChecked = checked
            item.coveredByPantry = home
            context.insert(item)
        }

        let stock: [(String, Double, Unit, PantryArea, Int?)] = [
            ("Spaghetti", 500, .g, .cupboard, nil), ("Olive oil", 700, .ml, .cupboard, nil), ("Eggs", 6, .piece, .fridge, 9),
            ("Butter", 250, .g, .fridge, 14), ("Chicken breast", 400, .g, .freezer, 60), ("Paprika", 40, .g, .spices, nil),
            ("Fresh cream", 250, .ml, .fridge, 1), ("Spinach", 150, .g, .fridge, 2), ("Yoghurt", 4, .piece, .fridge, 5),
            ("Frozen peas", 500, .g, .freezer, 120), ("Cumin", 30, .g, .spices, nil), ("Rice", 1, .kg, .cupboard, nil),
            ("Bananas", 3, .piece, .cupboard, 0),
        ]
        for (name, amount, unit, area, days) in stock {
            context.insert(PantryItem(name: name, amount: amount, unit: unit, area: area,
                                      useBy: days.flatMap { cal.date(byAdding: .day, value: $0, to: today) }))
        }
        let salt = PantryItem(name: "Salt", amount: 1, unit: .pack, area: .cupboard, isStaple: true)
        let flour = PantryItem(name: "Flour", amount: 0, unit: .kg, area: .cupboard, isStaple: true)
        flour.isOut = true
        context.insert(salt)
        context.insert(flour)
        try? context.save()
    }

    /// Sample receipt for the review screen (`-debugScreen receipt`).
    static var sampleReceipt: ReceiptScanResult {
        ReceiptScanResult(candidates: [
            ReceiptCandidate(name: "Fresh cream", amount: 250, unit: .ml, area: .fridge, sourceLine: "M-Bud Rahm 2.5dl"),
            ReceiptCandidate(name: "Cucumber", amount: 2, unit: .piece, area: .fridge, sourceLine: "Gurken"),
            ReceiptCandidate(name: "Spaghetti", amount: 500, unit: .g, area: .cupboard, sourceLine: "Spaghetti 500g"),
            ReceiptCandidate(name: "Chicken breast", amount: 400, unit: .g, area: .freezer, keepsDays: 90, sourceLine: "Pouletbrust"),
            ReceiptCandidate(name: "Carrier bag", amount: 1, unit: .piece, area: .cupboard, isFood: false, sourceLine: "Tragtasche"),
            ReceiptCandidate(name: "Dishwasher tabs", amount: 1, unit: .pack, area: .cupboard, isFood: false, sourceLine: "Spuelmaschinen Tabs"),
        ], source: .rules, notice: nil)
    }

    static var screen: String? { UserDefaults.standard.string(forKey: "debugScreen") }
}
#endif
