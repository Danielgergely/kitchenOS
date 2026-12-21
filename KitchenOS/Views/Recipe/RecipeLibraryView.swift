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
    
    @State private var isBooksExpanded = true
    @State private var isRecipesExpanded = true
    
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
    
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var showingFilters = false

    private var isCompact: Bool { sizeClass == .compact }
    private var gridColumns: [GridItem] {
        [GridItem(.adaptive(minimum: isCompact ? 160 : 200, maximum: isCompact ? 240 : 280), spacing: 16)]
    }
    private var bookSize: CGFloat { isCompact ? 150 : 190 }
    private var hasFilters: Bool { !selectedTags.isEmpty || !selectedFoodTypes.isEmpty }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 32) {
                    if hasFilters { activeFilters }
                    if !(filteredBooks.isEmpty && (hasFilters || !recipeSearchText.isEmpty)) {
                        booksSection
                    }
                    recipesSection
                }
                .padding(.vertical, 16)
            }
            .background(Color(.systemGroupedBackground))
            .searchable(text: $recipeSearchText, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search recipes and cookbooks")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showingFilters = true
                    } label: {
                        Label("Filter", systemImage: hasFilters ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                    }
                }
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
            .onAppear {
                if ["recipe", "cook", "editor"].contains(SampleData.screen ?? ""), let r = allRecipes.first { path.append(r) }
            }
            #endif
        }
    }

    private var activeFilters: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(selectedFoodTypes, id: \.self) { type in
                    FilterPill(title: type.info.name, icon: type.info.icon, isSystemImage: false, color: type.tint) {
                        withAnimation { selectedFoodTypes.removeAll { $0 == type } }
                    }
                }
                ForEach(selectedTags) { tag in
                    FilterPill(title: tag.name, icon: tag.icon, isSystemImage: false, color: tag.color.displayColor) {
                        withAnimation { selectedTags.removeAll { $0.id == tag.id } }
                    }
                }
            }
            .padding(.horizontal)
        }
    }

    private func sectionHeader(_ title: String, count: Int, expanded: Binding<Bool>) -> some View {
        Button {
            withAnimation(.spring(duration: 0.35, bounce: 0)) { expanded.wrappedValue.toggle() }
        } label: {
            HStack(spacing: 8) {
                Text(title)
                    .font(.system(.title2, design: .rounded, weight: .bold))
                    .foregroundStyle(.primary)
                Text("\(count)")
                    .font(.system(.title3, design: .rounded, weight: .semibold))
                    .foregroundStyle(.secondary)
                Image(systemName: "chevron.down")
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(.tertiary)
                    .rotationEffect(.degrees(expanded.wrappedValue ? 0 : -90))
                Spacer()
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal)
        .accessibilityLabel("\(title), \(count)")
        .accessibilityValue(expanded.wrappedValue ? "Expanded" : "Collapsed")
        .accessibilityAddTraits(.isHeader)
    }

    private var booksSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionHeader("My Cookbooks", count: filteredBooks.count, expanded: $isBooksExpanded)
            if isBooksExpanded {
                if filteredBooks.isEmpty {
                    Button {
                        showingAddBookOptions = true
                    } label: {
                        Label("New Cookbook", systemImage: "folder.badge.plus")
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                    .padding(.horizontal)
                } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 16) {
                        AddPlaceholderSquare(title: "New Cookbook", icon: "folder.badge.plus") {
                            showingAddBookOptions = true
                        }
                        .frame(width: bookSize, height: bookSize)

                        ForEach(filteredBooks) { book in
                            NavigationLink(value: book) {
                                RecipeBookSquare(book: book)
                                    .frame(width: bookSize, height: bookSize)
                            }
                            .buttonStyle(.plain)
                            .dropDestination(for: String.self) { droppedStrings, _ in
                                guard let idString = droppedStrings.first,
                                      let id = UUID(uuidString: idString),
                                      let recipeToMove = allRecipes.first(where: { $0.id == id }) else { return false }
                                withAnimation { recipeToMove.book = book }
                                return true
                            }
                        }
                    }
                    .padding(.horizontal)
                }
                .transition(.opacity)
                }
            }
        }
    }

    private var recipesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionHeader("All Recipes", count: filteredRecipes.count, expanded: $isRecipesExpanded)
            if isRecipesExpanded {
                if allRecipes.isEmpty {
                    ContentUnavailableView {
                        Label("No Recipes Yet", systemImage: "fork.knife")
                    } description: {
                        Text("Create one, or import it from a photo, a web link or your notes.")
                    } actions: {
                        Button("New Recipe") { showingAddRecipeSheet = true }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.large)
                    }
                    .padding(.vertical, 24)
                } else if filteredRecipes.isEmpty {
                    ContentUnavailableView.search(text: recipeSearchText)
                        .padding(.vertical, 24)
                } else {
                    LazyVGrid(columns: gridColumns, spacing: 16) {
                        ForEach(filteredRecipes) { recipe in
                            NavigationLink(value: recipe) {
                                RecipeSquare(recipe: recipe)
                                    .aspectRatio(1, contentMode: .fit)
                            }
                            .buttonStyle(.plain)
                            .draggable(recipe.id.uuidString) {
                                RecipeSquare(recipe: recipe)
                                    .frame(width: 160, height: 160)
                                    .opacity(0.8)
                            }
                        }
                    }
                    .padding(.horizontal)
                }
            }
        }
    }
}
