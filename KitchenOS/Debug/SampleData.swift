//
//  SampleData.swift
//  KitchenOS
//
//  DEBUG-only: `-seedSampleData` fills an empty library with a week of meals, a
//  shopping list and pantry stock so screens can be checked in the simulator.
//  `-debugTab <today|plan|recipes|store|shopping|pantry>` picks the first screen.
//

#if DEBUG
import Foundation
import SwiftData

enum SampleData {
    static var isRequested: Bool { ProcessInfo.processInfo.arguments.contains("-seedSampleData") }

    static var initialTab: AppTab? {
        guard let raw = UserDefaults.standard.string(forKey: "debugTab") else { return nil }
        return AppTab(rawValue: raw == "store" ? "recipes" : raw)
    }

    static var startsInStore: Bool { UserDefaults.standard.string(forKey: "debugTab") == "store" }

    /// The recipe the `recipe`, `cook` and `editor` debug screens open.
    static func showcase(_ recipes: [Recipe]) -> Recipe? {
        recipes.first { $0.title == "Chickpea Coconut Curry" } ?? recipes.first
    }

    /// `-samplePhotos <folder>`: the simulator reads the Mac's disk, so the photos never ship in the app.
    private static func photo(_ name: String) -> Data? {
        guard let folder = UserDefaults.standard.string(forKey: "samplePhotos") else { return nil }
        return try? Data(contentsOf: URL(fileURLWithPath: folder).appendingPathComponent(name + ".jpg"))
    }

    @MainActor
    static func seedIfRequested(in context: ModelContext) {
        guard isRequested, ((try? context.fetchCount(FetchDescriptor<Recipe>())) ?? 0) == 0 else { return }
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())

        func recipe(_ title: String, _ photoName: String, minutes: Int, servings: Int, type: FoodType = .mainDish, summary: String,
                    _ ingredients: [(String, Double, Unit, Category)], steps: String) -> Recipe {
            let r = Recipe(title: title, summary: summary, instructions: steps, type: type,
                           prepTime: PreparationTime(prepTime: minutes / 3, cookingTime: minutes - minutes / 3))
            r.servings = servings
            r.image = photo(photoName)
            r.setIngredients(ingredients.map { Ingredient(id: UUID(), name: $0.0, amount: $0.1, unit: $0.2, category: $0.3, tags: []) })
            context.insert(r)
            return r
        }
        let porridge = recipe("Overnight Oats with Berries", "oats", minutes: 10, servings: 2, type: .snack, summary: "Mix it at night, eat it in the morning.",
            [("Rolled oats", 100, .g, .breadsAndCerials), ("Milk", 3, .dl, .diary), ("Blueberries", 150, .g, .produce)], steps: """
            Stir the Rolled oats and Milk together in a bowl with a pinch of salt.
            Cover and leave in the fridge overnight.
            Loosen with a splash of milk and top with the Blueberries.
            """)
        let salad = recipe("Greek Salad with Feta", "greek", minutes: 15, servings: 2, type: .salad, summary: "Crisp, salty and done in a quarter of an hour.",
            [("Cucumber", 1, .piece, .produce), ("Tomato", 4, .piece, .produce), ("Feta", 200, .g, .diary)], steps: """
            Cut the Cucumber and Tomato into big chunks.
            Toss with olive oil, a little vinegar and dried oregano.
            Lay the Feta on top and break it up at the table.
            """)
        let pasta = recipe("Spaghetti alla Puttanesca", "puttanesca", minutes: 30, servings: 4, summary: "Tomato, olives and a little heat.",
            [("Spaghetti", 400, .g, .pastaRiceAndBeans), ("Canned tomatoes", 400, .g, .cannedFoodsAndSoups), ("Olives", 100, .g, .food)], steps: """
            Fry two sliced garlic cloves and a pinch of chilli in olive oil.
            Add the Canned tomatoes and simmer for 15 minutes.
            Cook the Spaghetti in salted water until al dente.
            Stir the Olives into the sauce, then toss with the pasta.
            """)
        let curry = recipe("Chickpea Coconut Curry", "curry", minutes: 40, servings: 4, summary: "Creamy, mild and mostly from the cupboard.",
            [("Chickpeas", 400, .g, .cannedFoodsAndSoups), ("Coconut milk", 400, .ml, .food), ("Spinach", 200, .g, .produce), ("Rice", 300, .g, .pastaRiceAndBeans)], steps: """
            Soften a chopped onion in oil for 5 minutes.
            Stir in the curry powder and fry until it smells good.
            Pour in the Coconut milk, add the Chickpeas and simmer for 20 minutes.
            Cook the Rice in the meantime.
            Fold in the Spinach until it wilts, season and serve.
            """)
        let salmon = recipe("Baked Salmon with Potatoes", "salmon", minutes: 45, servings: 2, summary: "One tray, one lemon.",
            [("Salmon fillet", 300, .g, .seaFood), ("Potatoes", 600, .g, .produce), ("Lemon", 1, .piece, .produce)], steps: """
            Heat the oven to 200 °C.
            Slice the Potatoes, oil and salt them, and roast for 25 minutes.
            Lay the Salmon fillet on top with slices of Lemon.
            Bake for another 12 minutes.
            """)
        let shakshuka = recipe("Shakshuka", "shakshuka", minutes: 25, servings: 2, summary: "Eggs in tomato, straight from the pan.",
            [("Eggs", 4, .piece, .diary), ("Canned tomatoes", 400, .g, .cannedFoodsAndSoups), ("Peppers", 2, .piece, .produce)], steps: """
            Soften the Peppers in olive oil with cumin and paprika.
            Add the Canned tomatoes and simmer for 10 minutes.
            Make four hollows and crack in the Eggs.
            Cover and cook until the whites are set, about 6 minutes.
            """)
        let limone = recipe("Pasta al Limone", "limone", minutes: 20, servings: 4, summary: "Lemon, butter, parmesan.",
            [("Spaghetti", 400, .g, .pastaRiceAndBeans), ("Lemon", 2, .piece, .produce), ("Parmesan", 80, .g, .diary)], steps: """
            Cook the Spaghetti and keep a cup of the water.
            Melt butter with the zest and juice of the Lemon.
            Toss the pasta in it with the Parmesan and some of the water until glossy.
            """)
        let cheesecake = recipe("Lemon Cheesecake", "cheesecake", minutes: 60, servings: 8, type: .desert, summary: "Best made the day before.",
            [("Cream cheese", 400, .g, .diary), ("Lemon", 2, .piece, .produce), ("Digestive biscuits", 200, .g, .bakery)], steps: """
            Crush the Digestive biscuits, mix with melted butter and press into a tin.
            Beat the Cream cheese with sugar, eggs and the zest of the Lemon.
            Bake at 160 °C for 45 minutes and let it cool in the oven.
            """)
        let garlic = recipe("Garlic Bread", "garlic", minutes: 15, servings: 4, type: .side, summary: "Gone before the pasta.",
            [("Baguette", 1, .piece, .bakery), ("Butter", 80, .g, .diary), ("Garlic", 4, .piece, .produce)], steps: """
            Mash the Butter with the crushed Garlic and parsley.
            Slice the Baguette, spread it and bake at 200 °C for 10 minutes.
            """)
        let bruschetta = recipe("Bruschetta", "bruschetta", minutes: 15, servings: 4, type: .starter, summary: "For ripe tomatoes only.",
            [("Tomato", 4, .piece, .produce), ("Baguette", 1, .piece, .bakery), ("Basil", 1, .pack, .produce)], steps: """
            Dice the Tomato, salt it and leave it for 10 minutes.
            Toast slices of Baguette and rub them with garlic.
            Top with the tomato, Basil and olive oil.
            """)

        for (title, icon, recipes) in [("Pasta Night", "fork.knife", [limone, pasta, garlic]), ("Quick Lunches", "sun.max", [salad, bruschetta]), ("Sweet Things", "birthday.cake", [cheesecake])] {
            let book = RecipeBook(title: title)
            book.icon = icon
            context.insert(book)
            recipes.forEach { $0.book = book }
        }

        // (day offset, [(slot, recipe or custom title, cooking type)])
        let plan: [(Int, [(MealType, Recipe?, String?, CookingType)])] = [
            (-9, [(.dinner, limone, nil, .homeCooked)]),
            (-6, [(.dinner, limone, nil, .homeCooked)]),
            (-4, [(.dinner, salmon, nil, .homeCooked)]),
            (-3, [(.breakfast, porridge, nil, .homeCooked), (.dinner, shakshuka, nil, .homeCooked)]),
            (-2, [(.lunch, salad, nil, .homeCooked), (.dinner, curry, nil, .homeCooked)]),
            (-1, [(.breakfast, porridge, nil, .homeCooked), (.lunch, bruschetta, nil, .homeCooked), (.dinner, pasta, nil, .homeCooked)]),
            (0, [(.breakfast, porridge, nil, .homeCooked), (.lunch, salad, nil, .homeCooked), (.dinner, curry, nil, .homeCooked)]),
            (1, [(.breakfast, porridge, nil, .homeCooked), (.lunch, nil, "Leftovers", .leftovers), (.dinner, salmon, nil, .homeCooked), (.snack, nil, "Apple and nuts", .homeCooked)]),
            (2, [(.breakfast, porridge, nil, .homeCooked), (.lunch, bruschetta, nil, .homeCooked), (.dinner, nil, "Dinner at Luigi's", .eatingOut)]),
            (3, [(.lunch, salad, nil, .homeCooked), (.dinner, shakshuka, nil, .homeCooked)]),
            (4, [(.breakfast, porridge, nil, .homeCooked), (.dinner, garlic, nil, .homeCooked)]),
            (5, [(.dinner, pasta, nil, .homeCooked), (.snack, cheesecake, nil, .homeCooked)]),
        ]
        for (offset, meals) in plan {
            guard let date = cal.date(byAdding: .day, value: offset, to: today) else { continue }
            let day = Day(date: date)
            context.insert(day)
            for (slot, recipe, title, cooking) in meals {
                let meal = PlannedMeal(type: slot, day: day, title: title, recipe: recipe, cookingType: cooking)
                if offset < 0 { meal.cookedAt = date }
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
            (-3, [(mia, -1), (leo, 1), (me, 1)]), (-1, [(mia, -1), (leo, 1), (me, 1)]),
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
            ("Lemon", 3, .piece, false, false), ("Baguette", 1, .piece, false, false), ("Spaghetti", 400, .g, false, true),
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
