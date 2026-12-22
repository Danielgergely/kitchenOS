//
//  RecipeLibraryView.swift
//  KitchenOS
//
//  Created by Daniel Gergely on 2/28/26.
//
import SwiftUI
import SwiftData
import UniformTypeIdentifiers

struct RecipeLibraryView: View {
    @Environment(\.modelContext) private var modelContext
    
    @Query(sort: \RecipeBook.title) private var books: [RecipeBook]
    @Query(sort: \Recipe.title) private var allRecipes: [Recipe]
    
    @State private var showingAddBookSheet = false
    @State private var showingAddRecipeSheet: Bool = false
    
    // State variables for the import flow
    @State private var showingAddBookOptions = false
    @State private var showingFileImporter = false
    @State private var pendingImport: TransferBackup? = nil
    @State private var importError: String?
    @State private var showingOverwriteAlert = false
    @State private var collidingBookName = ""
    
    @State private var scope: LibraryScope = .all
    
    @State private var path = NavigationPath()
    @State private var recipeSearchText = ""
    
    
    // Filtering & Search
    var filteredBooks: [RecipeBook] {
        if recipeSearchText.isEmpty { return books }
        return books.filter { $0.title.localizedCaseInsensitiveContains(recipeSearchText) }
    }
    
    var filteredRecipes: [Recipe] {
        var result = allRecipes
        
        // Text Search
        if !recipeSearchText.isEmpty {
            result = result.filter { recipe in
                recipe.summary.localizedCaseInsensitiveContains(recipeSearchText) ||
                recipe.title.localizedCaseInsensitiveContains(recipeSearchText)
            }
        }
        
        // Food Type Filter
        if !selectedFoodTypes.isEmpty {
            result = result.filter { selectedFoodTypes.contains($0.type) }
        }
        
        // Tag Filter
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
    
    @State private var selectedTags: [Tag] = []
    @State private var selectedFoodTypes: [FoodType] = []
    
    @State private var showingFilters = false

    @Environment(\.dynamicTypeSize) private var typeSize
    private var gridColumns: [GridItem] { .dishTiles(typeSize) }
    private var hasFilters: Bool { !selectedTags.isEmpty || !selectedFoodTypes.isEmpty }

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if scope == .store {
                    RecipeStoreView(search: recipeSearchText) { scopePicker }
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {
                            scopePicker
                            if scope == .books { booksGrid } else {
                                if hasFilters { activeFilters }
                                recipesGrid
                            }
                        }
                        .padding(.top, 4)
                        .padding(.bottom, 24)
                    }
                }
            }
            .themedGround()
            .searchable(text: $recipeSearchText, prompt: "Search")
            .toolbar {
                if scope == .all { ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showingFilters = true
                    } label: {
                        Label("Filter", systemImage: hasFilters ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease")
                    }
                } }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("New Recipe", systemImage: "fork.knife") { showingAddRecipeSheet = true }
                        Button("New Cookbook", systemImage: "books.vertical") { showingAddBookSheet = true }
                        Button("Import Cookbook", systemImage: "square.and.arrow.down") { showingFileImporter = true }
                    } label: {
                        Label("Add", systemImage: "plus")
                    }
                }
            }
            .sheet(isPresented: $showingFilters) {
                FilterSelectorPopover(selectedTags: $selectedTags, selectedFoodTypes: $selectedFoodTypes)
                    .presentationDetents([.medium, .large])
            }
            .navigationDestination(for: RecipeBook.self) { book in
                RecipeBookDetailView(book: book)
            }
            .navigationDestination(for: Recipe.self) { recipe in
                RecipeDetailView(recipe: recipe)
            }
            .navigationTitle("Recipes")
            .navigationBarTitleDisplayMode(.large)
            .sheet(isPresented: $showingAddBookSheet) {
                RecipeBookEditorSheet()
            }
            .sheet(isPresented: $showingAddRecipeSheet) {
                RecipeEditorSheet()
            }
            // NEW: The action sheet asking the user how they want to add the book
            .confirmationDialog("Add Cookbook", isPresented: $showingAddBookOptions, titleVisibility: .visible) {
                Button("Create New Cookbook") {
                    showingAddBookSheet = true
                }
                Button("Import Cookbook") {
                    showingFileImporter = true
                }
                Button("Cancel", role: .cancel) { }
            }
            // The file importer that reads the file and checks for ID collisions
            .fileImporter(isPresented: $showingFileImporter, allowedContentTypes: [.json]) { result in
                switch result {
                case .success(let url):
                    do {
                        // Peek at the file
                        let backup = try DataExchangeService.peekImportFile(from: url)
                        
                        // Check for collisions against existing books
                        if let incomingBook = backup.books.first,
                           books.contains(where: { $0.id == incomingBook.id }) {
                            
                            // Collision found! Stage the import and ask the user.
                            self.collidingBookName = incomingBook.title
                            self.pendingImport = backup
                            self.showingOverwriteAlert = true
                            
                        } else {
                            // No collision, safe to import immediately!
                            try DataExchangeService.executeImport(backup: backup, context: modelContext, overwrite: false)
                        }
                    } catch {
                        print("❌ Failed to parse import file: \(error)")
                        importError = error.localizedDescription
                    }
                case .failure(let error):
                    importError = error.localizedDescription
                }
            }
            // The alert that asks the user if they want to overwrite
            .alert("Book Already Exists", isPresented: $showingOverwriteAlert) {
                Button("Overwrite", role: .destructive) {
                    if let backup = pendingImport {
                        do {
                            try DataExchangeService.executeImport(backup: backup, context: modelContext, overwrite: true)
                        } catch {
                            importError = error.localizedDescription
                        }
                        pendingImport = nil
                    }
                }
                Button("Cancel", role: .cancel) {
                    pendingImport = nil
                }
            } message: {
                Text("You already have '\(collidingBookName)' in your library. Do you want to overwrite it and replace all its recipes?")
            }
            .alert("Import failed", isPresented: Binding(
                get: { importError != nil },
                set: { if !$0 { importError = nil } }
            )) {
                Button("OK", role: .cancel) { }
            } message: {
                Text("Nothing was changed. \(importError ?? "")")
            }
            .scrollDismissesKeyboard(.interactively)
            #if DEBUG
            .onAppear(perform: openDebugScreen)
            #endif
        }
    }

    #if DEBUG
    private func openDebugScreen() {
        if SampleData.startsInStore { scope = .store }
        let screen = SampleData.screen ?? ""
        if screen == "cookbooks" { scope = .books }
        if ["recipe", "cook", "editor"].contains(screen), let recipe = SampleData.showcase(allRecipes) { path.append(recipe) }
    }
    #endif

    private var activeFilters: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(selectedFoodTypes, id: \.self) { type in
                    FilterPill(title: type.info.name, icon: type.info.icon, isSystemImage: false) {
                        withAnimation { selectedFoodTypes.removeAll { $0 == type } }
                    }
                }
                ForEach(selectedTags) { tag in
                    FilterPill(title: tag.name, icon: tag.icon, isSystemImage: false) {
                        withAnimation { selectedTags.removeAll { $0.id == tag.id } }
                    }
                }
            }
            .padding(.horizontal)
        }
        .clipped()
    }

    private var scopePicker: some View {
        ChipPicker(options: LibraryScope.allCases.map { ($0, $0.title) }, selection: $scope)
    }

    @ViewBuilder
    private var booksGrid: some View {
        if books.isEmpty {
            ContentUnavailableView {
                Label("No Cookbooks Yet", systemImage: "books.vertical")
            } actions: {
                Button("New Cookbook") { showingAddBookOptions = true }.buttonStyle(.blockCompact)
            }
            .padding(.vertical, 24)
        } else if filteredBooks.isEmpty {
            ContentUnavailableView.search(text: recipeSearchText).padding(.vertical, 24)
        } else {
            LazyVGrid(columns: gridColumns, spacing: 12) {
                ForEach(filteredBooks) { book in
                    NavigationLink(value: book) { RecipeBookSquare(book: book) }
                        .buttonStyle(.pressable)
                }
                AddPlaceholderSquare(title: "New Cookbook") { showingAddBookOptions = true }
            }
            .padding(.horizontal, 16)
        }
    }

    @ViewBuilder
    private var recipesGrid: some View {
        if allRecipes.isEmpty {
            ContentUnavailableView {
                Label("No Recipes Yet", systemImage: "fork.knife")
            } description: {
                Text("Create one, or import it from a photo, a web link or your notes.")
            } actions: {
                Button("New Recipe") { showingAddRecipeSheet = true }.buttonStyle(.blockCompact)
            }
            .padding(.vertical, 24)
        } else if filteredRecipes.isEmpty {
            if recipeSearchText.isEmpty {
                ContentUnavailableView("No Matching Recipes", systemImage: "line.3.horizontal.decrease").padding(.vertical, 24)
            } else {
                ContentUnavailableView.search(text: recipeSearchText).padding(.vertical, 24)
            }
        } else {
            LazyVGrid(columns: gridColumns, spacing: 12) {
                ForEach(filteredRecipes) { recipe in
                    NavigationLink(value: recipe) { RecipeSquare(recipe: recipe) }
                        .buttonStyle(.pressable)
                }
            }
            .padding(.horizontal, 16)
        }
    }
}

enum LibraryScope: CaseIterable {
    case all, books, store

    var title: String {
        switch self {
        case .all: "All"
        case .books: "Cookbooks"
        case .store: "Store"
        }
    }
}
