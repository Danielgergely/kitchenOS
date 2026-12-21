//
//  ContentView.swift
//  KitchenOS
//
//  Created by Daniel Gergely on 2/16/26.
//
import SwiftUI
import SwiftData
import CoreData
import Combine

enum NavigationItem: String, CaseIterable, Identifiable {
    case dashboard = "Dashboard"
    case calendar = "Week Plan"
    case recipes = "Recipes"
    case shopping = "Shopping List"
    case store = "Recipe Store"
    case pantry = "Pantry"
    
    var id: String { self.rawValue }
    
    var icon: String {
        switch self {
        case .dashboard: return "house"
        case .calendar: return "calendar"
        case .recipes: return "book.pages"
        case .shopping: return "list.bullet.clipboard"
        case .store: return "storefront"
        case .pantry: return "cabinet"
        }
    }
}

/// Tabs on compact width; Dashboard and Recipe Store live behind More.
enum CompactTab: Hashable {
    case plan, recipes, shopping, pantry, more

    init(_ item: NavigationItem?) {
        switch item {
        case .calendar, nil: self = .plan
        case .recipes: self = .recipes
        case .shopping: self = .shopping
        case .pantry: self = .pantry
        case .dashboard, .store: self = .more
        }
    }

    var item: NavigationItem? {
        switch self {
        case .plan: return .calendar
        case .recipes: return .recipes
        case .shopping: return .shopping
        case .pantry: return .pantry
        case .more: return nil
        }
    }
}

struct ContentView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Query(filter: #Predicate<ShoppingItem> { $0.isChecked == false }) private var pendingShopping: [ShoppingItem]
    private var pendingShoppingCount: Int { pendingShopping.count }

    // `selectedItem` is the one source of truth; the tab bar and the sidebar are views onto it,
    // so folding or unfolding a Duo keeps the screen.
    @State private var selectedItem: NavigationItem? = .calendar
    @State private var morePath: [NavigationItem] = []
    @State private var showSettings: Bool = false
    @State private var columnVisibility: NavigationSplitViewVisibility = .automatic
    @State private var remoteChangeTask: Task<Void, Never>?

    private var isCompact: Bool { sizeClass == .compact }

    var body: some View {
        Group {
            if isCompact { tabShell } else { splitShell }
        }
        .sheet(isPresented: $showSettings) {
            SettingsView()
        }
        .onAppear {
            #if DEBUG
            SampleData.seedIfRequested(in: modelContext)
            if let item = SampleData.initialItem { selectedItem = item }
            if UserDefaults.standard.bool(forKey: "debugSettings") { showSettings = true }
            #endif
            syncMorePath()
        }
        .onChange(of: sizeClass) { _, _ in syncMorePath() }
        .task {
            // Give the app a moment to render before doing heavy lifting
            try? await Task.sleep(for: .seconds(2))
            if HouseholdStore.ensureMe(in: modelContext) { try? modelContext.save() }
            RecordDeduplicator.run(in: modelContext)
            ProfilingEngine.updateLearnedPreferences(context: modelContext)
            PantryService.shared.rescheduleExpiryReminders(in: modelContext)
        }
        // CloudKit imports can bring in a second copy of a day or of the profile.
        .onReceive(NotificationCenter.default.publisher(for: .NSPersistentStoreRemoteChange).receive(on: RunLoop.main)) { _ in
            remoteChangeTask?.cancel()
            remoteChangeTask = Task {
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled else { return }
                RecordDeduplicator.run(in: modelContext)
            }
        }
    }

    // MARK: Compact (iPhone, folded Duo, Slide Over)

    private var tabBinding: Binding<CompactTab> {
        Binding(
            get: { CompactTab(selectedItem) },
            set: { tab in
                if let item = tab.item {
                    selectedItem = item
                } else if CompactTab(selectedItem) != .more {
                    selectedItem = .dashboard
                    morePath = []
                }
            }
        )
    }

    private var tabShell: some View {
        TabView(selection: tabBinding) {
            Tab("Plan", systemImage: NavigationItem.calendar.icon, value: CompactTab.plan) {
                NavigationStack { WeekPlanView() }
            }
            Tab("Recipes", systemImage: NavigationItem.recipes.icon, value: CompactTab.recipes) {
                RecipeLibraryView()
            }
            Tab("Shopping", systemImage: NavigationItem.shopping.icon, value: CompactTab.shopping) {
                ShoppingListView()
            }
            .badge(pendingShoppingCount)
            Tab("Pantry", systemImage: NavigationItem.pantry.icon, value: CompactTab.pantry) {
                PantryView()
            }
            Tab("More", systemImage: "ellipsis", value: CompactTab.more) {
                moreTab
            }
        }
    }

    private var moreTab: some View {
        NavigationStack(path: $morePath) {
            List {
                ForEach([NavigationItem.dashboard, .store]) { item in
                    NavigationLink(value: item) {
                        Label(item.rawValue, systemImage: item.icon)
                    }
                }
                Button {
                    showSettings = true
                } label: {
                    Label("Settings", systemImage: "gearshape")
                }
                .tint(.primary)
            }
            .navigationTitle("More")
            .navigationDestination(for: NavigationItem.self) { item in
                switch item {
                case .store: RecipeStoreView()
                default: DashboardView(isSidebarOpen: false)
                }
            }
        }
        .onChange(of: morePath) { _, path in
            if let last = path.last { selectedItem = last }
        }
    }

    /// Entering compact with Dashboard or Store open pushes it onto the More stack.
    private func syncMorePath() {
        guard isCompact else {
            if selectedItem == nil { selectedItem = .dashboard }
            return
        }
        if let item = selectedItem, CompactTab(item) == .more { morePath = [item] }
    }

    // MARK: Regular (iPad, unfolded Duo)

    private var splitShell: some View {
        ZStack(alignment: .bottomTrailing) {
            NavigationSplitView(columnVisibility: $columnVisibility) {
                List(NavigationItem.allCases, selection: $selectedItem) { item in
                    NavigationLink(value: item) {
                        Label {
                            Text(item.rawValue)
                        } icon: {
                            Image(systemName: item.icon)
                        }
                    }
                }
                .navigationTitle("MealOS")
                .navigationSplitViewColumnWidth(min: 200, ideal: 250, max: 300)
                .safeAreaInset(edge: .bottom) {
                    HStack {
                        Button {
                            showSettings = true
                        } label: {
                            Image(systemName: "gearshape")
                                .font(.title2)
                                .foregroundStyle(.secondary)
                                .padding(12)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Settings")

                        Spacer()
                    }
                    .padding(.horizontal, 8)
                    .padding(.bottom, 8)
                }
            } detail: {
                if let selectedItem {
                    switch selectedItem {
                    case .dashboard:
                        DashboardView(isSidebarOpen: columnVisibility != .detailOnly)
                    case .calendar:
                        WeekPlanView()
                            .navigationTitle("Week Plan")
                    case .recipes:
                        RecipeLibraryView()
                    case .shopping:
                        ShoppingListView()
                    case .store:
                        NavigationStack { RecipeStoreView() }
                    case .pantry:
                        PantryView()
                    }
                } else {
                    Text("Please select an item from the sidebar")
                }
            }
            if selectedItem == .recipes {
                ShoppingOverlayView()
                    .allowsHitTesting(true)
            }
        }
    }
}
