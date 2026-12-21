//
//  SchemaVersions.swift
//  KitchenOS
//
import SwiftData

// V1 is the schema shipped up to build 43 and points at the live model classes.
// Before changing any @Model for V2, copy the V1 classes in here as nested types.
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
}

enum MealOSMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] { [SchemaV1.self] }
    static var stages: [MigrationStage] { [] }
}
