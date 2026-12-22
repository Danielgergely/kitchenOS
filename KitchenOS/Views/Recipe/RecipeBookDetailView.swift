//
//  RecipeBookDetailView.swift
//  KitchenOS
//
//  Created by Daniel Gergely on 2/28/26.
//
import SwiftUI
import SwiftData

struct RecipeBookDetailView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    @Bindable var book: RecipeBook
    @Environment(\.dynamicTypeSize) private var typeSize
    
    @State private var isShowingEditSheet = false
    @State private var deleteWhenGone = false
    @State private var isShowingAddRecipeSheet = false
    @State private var exportFile: ExportFile?
    @State private var showExportFailed = false
    
    @State private var searchText = ""
    @State private var showingFilters = false
    @State private var selectedTags: [Tag] = []
    @State private var selectedFoodTypes: [FoodType] = []
        
    var filteredRecipes: [Recipe] {
        guard let recipes = book.recipes else { return [] }
        var result = recipes
        
        // 1. Text Search
        if !searchText.isEmpty {
            result = result.filter { recipe in
                recipe.summary.localizedCaseInsensitiveContains(searchText) ||
                recipe.title.localizedCaseInsensitiveContains(searchText)
            }
        }
        
        // 2. Food Type Filter
        if !selectedFoodTypes.isEmpty {
            result = result.filter { selectedFoodTypes.contains($0.type) }
        }
        
        // 3. Tag Filter
        if !selectedTags.isEmpty {
            result = result.filter { recipe in
                let recipeTagIds = (recipe.tags ?? []).map { $0.id }
                return selectedTags.allSatisfy { selectedTag in
                    recipeTagIds.contains(selectedTag.id)
                }
            }
        }
        
        return result
    }
    
    private var hasFilters: Bool { !selectedTags.isEmpty || !selectedFoodTypes.isEmpty }

    var body: some View {
        ScrollView {
            LazyVGrid(columns: .dishTiles(typeSize), spacing: 12) {
                ForEach(filteredRecipes) { recipe in
                    NavigationLink(value: recipe) {
                        RecipeSquare(recipe: recipe) {
                            withAnimation(.spring()) { recipe.book = nil }
                        }
                    }
                    .buttonStyle(.pressable)
                }
                if searchText.isEmpty && !hasFilters {
                    AddPlaceholderSquare(title: "New Recipe") { isShowingAddRecipeSheet = true }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            if filteredRecipes.isEmpty && (hasFilters || !searchText.isEmpty) {
                ContentUnavailableView.search(text: searchText)
            }
        }
        .themedGround()
        .searchable(text: $searchText, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "Search cookbook")
        .sheet(isPresented: $showingFilters) {
            FilterSelectorPopover(selectedTags: $selectedTags, selectedFoodTypes: $selectedFoodTypes)
                .presentationDetents([.medium, .large])
        }
        .navigationTitle(book.title)
        .navigationSubtitle((book.recipes?.count.description ?? "0") + " recipes")
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Filter", systemImage: hasFilters ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease") { showingFilters = true }
            }
            ToolbarItem(placement: .primaryAction) {
                Button {
                    if let url = DataExchangeService.exportBook(book) {
                        exportFile = ExportFile(url: url)
                    } else {
                        showExportFailed = true
                    }
                } label: {
                    Image(systemName: "square.and.arrow.up")
                }
            }
            ToolbarItem(placement: .primaryAction) {
                Button("Edit") {
                    isShowingEditSheet = true
                }
            }
        }
        .sheet(isPresented: $isShowingEditSheet) {
            RecipeBookEditorSheet(bookToEdit: book) {
                deleteWhenGone = true
                dismiss()
            }
        }
        .onDisappear {
            guard deleteWhenGone else { return }
            RecipeDeletion.delete(book, in: modelContext)
            try? RecipeDeletion.save(modelContext)
        }
        .alert("Export Failed", isPresented: $showExportFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("The file could not be created. Please try again.")
        }
        .sheet(item: $exportFile) { file in
            ShareSheet(activityItems: [file.url])
        }
        .sheet(isPresented: $isShowingAddRecipeSheet) {
            RecipeEditorSheet(initialBook: book)
        }
        .scrollDismissesKeyboard(.interactively)
    }
}
