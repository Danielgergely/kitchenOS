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

struct ContentView: View {
    @Environment(\.modelContext) private var modelContext
    
    @State private var selectedItem: NavigationItem? = .calendar
    @State private var showSettings: Bool = false
    @State private var columnVisibility: NavigationSplitViewVisibility = .automatic
    @State private var remoteChangeTask: Task<Void, Never>?
    
    var body: some View {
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
                        
                        Spacer()
                    }
                    .padding(.horizontal, 8)
                    .padding(.bottom, 8)
                }
                .sheet(isPresented: $showSettings) {
                    SettingsView()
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
                        RecipeStoreView()
                    case .pantry:
                        ContentUnavailableView("Pantry", systemImage: "cabinet", description: Text("Coming soon"))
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
        .task {
            // Give the app a moment to render before doing heavy lifting
            try? await Task.sleep(for: .seconds(2))
            RecordDeduplicator.run(in: modelContext)
            ProfilingEngine.updateLearnedPreferences(context: modelContext)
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
}
