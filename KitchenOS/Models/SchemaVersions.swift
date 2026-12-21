//
//  SchemaVersions.swift
//  KitchenOS
//
import Foundation
import SwiftData

typealias CurrentSchema = SchemaV2

// V2 (pantry, household): adds PantryItem, HouseholdMember, MealVote, PlannedMeal.cookedAt/makesExtra/votes, Recipe.servings and ShoppingItem pantry fields.
// Before changing any @Model again, freeze the V2 classes here like V1 below.
enum SchemaV2: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(2, 0, 0) }

    static var models: [any PersistentModel.Type] {
        [
            Ingredient.self,
            RecipeBook.self,
            Recipe.self,
            PlannedMeal.self,
            ShoppingItem.self,
            Tag.self,
            Day.self,
            UserPreferences.self,
            PantryItem.self,
            HouseholdMember.self,
            MealVote.self,
        ]
    }
}

enum MealOSMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] { [SchemaV1.self, SchemaV2.self] }
    static var stages: [MigrationStage] {
        [.lightweight(fromVersion: SchemaV1.self, toVersion: SchemaV2.self)]
    }
}

// V1 is the schema shipped up to build 43, frozen as it was. Stored properties,
// attributes and relationships must stay byte-for-byte what shipped.
enum SchemaV1: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(1, 0, 0) }

    static var models: [any PersistentModel.Type] {
        [
            Ingredient.self,
            RecipeBook.self,
            Recipe.self,
            PlannedMeal.self,
            ShoppingItem.self,
            Tag.self,
            Day.self,
            UserPreferences.self,
        ]
    }

    @Model
    final class Ingredient {
        var id: UUID = UUID()
        var name: String = ""
        var amount: Double = 1.0
        var unit: Unit = Unit.piece
        var category: Category = Category.general

        var desc: String?
        var icon: String?
        @Attribute(.externalStorage) var image: Data?
        var calories: Int?

        @Relationship(inverse: \Recipe.ingredients)
        var recipe: Recipe?

        @Relationship(inverse: \Tag.ingredients)
        var tags: [Tag]? = []

        init() {}
    }

    @Model
    class RecipeBook {
        var id: UUID = UUID()
        var storefrontId: UUID?
        var title: String = ""
        var desc: String?
        var icon: String = "folder"
        @Attribute(.externalStorage) var image: Data?

        @Relationship(deleteRule: .cascade, inverse: \Recipe.book)
        var recipes: [Recipe]? = []

        init() {}
    }

    @Model
    final class Recipe {
        var id: UUID = UUID()
        var title: String = ""
        var summary: String = ""
        var instructions: String = ""

        @Attribute(.externalStorage) var image: Data?
        var webLink: URL?
        var type: FoodType = FoodType.mainDish

        var prepTime: PreparationTime = PreparationTime()
        var ingredients: [Ingredient]? = []

        var book: RecipeBook?

        var sourceRecipeId: UUID?

        @Relationship(inverse: \Tag.recipes)
        var tags: [Tag]? = []

        @Relationship(inverse: \PlannedMeal.recipe)
        var plannedMeals: [PlannedMeal]? = []

        init() {}
    }

    @Model
    final class PlannedMeal {
        var type: MealType = MealType.dinner
        var guestCount: Int?
        var notes: String = ""
        var title: String?

        @Relationship(deleteRule: .nullify) var recipe: Recipe?

        var day: Day?

        var cookingType: CookingType? = CookingType.homeCooked

        var historicalRecipeName: String?
        var historicalTags: [String]?
        var ratingGiven: Int?

        var sharedRecipeData: Data?

        init() {}
    }

    @Model
    class ShoppingItem {
        var name: String = ""
        var amount: Double = 1.0
        var unit: Unit = Unit.piece
        var isChecked: Bool = false
        var createdAt: Date = Date()
        var reminderId: String? = nil

        init() {}
    }

    @Model
    final class Tag {
        var id: UUID = UUID()
        var name: String = ""
        var color: TagColor = TagColor.blue
        var icon: String = ""

        var recipes: [Recipe]?
        var ingredients: [Ingredient]?

        init() {}
    }

    @Model
    final class Day {
        var date: Date = Date()
        var note: String?

        @Relationship(deleteRule: .cascade, inverse: \PlannedMeal.day)
        var plannedMeals: [PlannedMeal]? = []

        init() {}
    }

    @Model
    final class UserPreferences {
        var cookingSkillLevel: SkillLevel = SkillLevel.intermediate
        var dietaryPreferences: DietaryPreference = DietaryPreference.none
        var allergies: [String] = []
        var dislikedIngredients: [String] = []
        var targetDailyCalories: Int?
        var eatOutFrequency: Int?
        var takeOutFrequency: Int?
        var maxPrepTimeMinutes: Int?
        var planLeftovers: Bool = false

        var favoriteTags: [String] = []
        var favoriteIngredients: [String] = []
        var foodTypeFrequencies: [String: Int] = [:]

        var id: String = "currentUser"

        init() {}
    }
}
