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

        func recipe(_ title: String, minutes: Int, servings: Int, _ ingredients: [(String, Double, Unit, Category)]) -> Recipe {
            let r = Recipe(title: title, prepTime: PreparationTime(prepTime: minutes / 3, cookingTime: minutes - minutes / 3))
            r.servings = servings
            r.ingredients = ingredients.map { Ingredient(id: UUID(), name: $0.0, amount: $0.1, unit: $0.2, category: $0.3, tags: []) }
            context.insert(r)
            return r
        }
        let porridge = recipe("Overnight Oats with Berries", minutes: 10, servings: 2, [("Rolled oats", 100, .g, .breadsAndCerials), ("Milk", 3, .dl, .diary), ("Blueberries", 150, .g, .produce)])
        let salad = recipe("Greek Salad with Feta", minutes: 15, servings: 2, [("Cucumber", 1, .piece, .produce), ("Tomato", 4, .piece, .produce), ("Feta", 200, .g, .diary)])
        let pasta = recipe("Spaghetti alla Puttanesca", minutes: 30, servings: 4, [("Spaghetti", 400, .g, .pastaRiceAndBeans), ("Canned tomatoes", 400, .g, .cannedFoodsAndSoups), ("Olives", 100, .g, .food)])
        let curry = recipe("Chickpea Coconut Curry", minutes: 40, servings: 4, [("Chickpeas", 400, .g, .cannedFoodsAndSoups), ("Coconut milk", 400, .ml, .food), ("Spinach", 200, .g, .produce)])
        let salmon = recipe("Baked Salmon with Potatoes", minutes: 45, servings: 2, [("Salmon fillet", 300, .g, .seaFood), ("Potatoes", 600, .g, .produce), ("Lemon", 1, .piece, .produce)])
        let tacos = recipe("Black Bean Tacos", minutes: 25, servings: 4, [("Tortillas", 8, .piece, .bakery), ("Black beans", 400, .g, .cannedFoodsAndSoups), ("Avocado", 2, .piece, .produce)])

        // (day offset, [(slot, recipe or custom title, cooking type)])
        let plan: [(Int, [(MealType, Recipe?, String?, CookingType)])] = [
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
            ("Baby spinach", 150, .g, .fridge, 1), ("Yoghurt", 500, .g, .fridge, 2),
        ]
        for (name, amount, unit, area, days) in stock {
            context.insert(PantryItem(name: name, amount: amount, unit: unit, area: area,
                                      useBy: days.flatMap { cal.date(byAdding: .day, value: $0, to: today) }))
        }
        try? context.save()
    }
}
#endif
