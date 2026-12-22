//
//  RecipePickerSheet.swift
//  KitchenOS
//
//  Created by Daniel Gergely on 2/19/26.
//
import SwiftUI
import SwiftData

struct RecipePickerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Recipe.title) private var recipes: [Recipe]
    
    var prefilledDate: Date? = nil
    var prefilledMealType: MealType? = nil
    
    var onSelectRecipe: (Recipe) -> Void
    var onSelectCustomMeal: (String, CookingType) -> Void
    
    @State private var selectedCookingType: CookingType = .homeCooked
    @State private var customMealTitle: String = ""
    @State private var searchText = ""
    @State private var showingRecommendation = false
        
    var filteredRecipes: [Recipe] {
        if searchText.isEmpty { return recipes }
        return recipes.filter { $0.title.localizedCaseInsensitiveContains(searchText) }
    }
    
    var body: some View {
        NavigationStack {
            ThemedList {
                Section {
                    CookingTypeSelector(selection: $selectedCookingType)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
                
                if selectedCookingType == .homeCooked {
                    
                    Section {
                        Button {
                            showingRecommendation = true
                        } label: {
                            Label("Suggest a Meal", systemImage: "wand.and.stars")
                        }
                        .buttonStyle(BlockButtonStyle(fill: Theme.yellow, ink: Theme.onBright, height: 52))
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                    }
                    
                    Section {
                        if filteredRecipes.isEmpty {
                            Text("No recipes found")
                        } else {
                            ForEach(filteredRecipes) { recipe in
                                Button {
                                    onSelectRecipe(recipe)
                                    dismiss()
                                } label: {
                                    DishRow(recipe: recipe, detail: "\(recipe.prepTime.totalMinutes) min · \(recipe.type.info.name)")
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    } header: {
                        Text("Recipes")
                    }
                } else {
                    Section {
                        TextField("What are you having?", text: $customMealTitle)
                    } header: {
                        Text("Meal Details")
                    }
                }
            }
            .searchable(text: $searchText, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search recipes")
            .navigationTitle("Pick a Meal")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                if selectedCookingType != .homeCooked {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") {
                            onSelectCustomMeal(customMealTitle, selectedCookingType)
                            dismiss()
                        }
                        .disabled(customMealTitle.isEmpty)
                    }
                }
            }
            .sheet(isPresented: $showingRecommendation) {
                RecommendationSheet(
                    prefilledDate: prefilledDate,
                    prefilledMealType: prefilledMealType
                ) { recipe in
                    onSelectRecipe(recipe)
                    showingRecommendation = false
                    dismiss()
                }
            }
        }
    }
}
