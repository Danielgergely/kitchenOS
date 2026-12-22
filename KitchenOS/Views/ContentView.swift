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

enum AppTab: String, CaseIterable {
    case today, plan, recipes, shopping, pantry
}

/// One tab view for every size, so folding a Duo or resizing a window keeps the screen and any open sheet.
struct ContentView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(filter: #Predicate<ShoppingItem> { $0.isChecked == false && $0.coveredByPantry == false })
    private var toBuy: [ShoppingItem]

    @State private var tab: AppTab = .today
    @State private var showSettings = false
    @State private var remoteChangeTask: Task<Void, Never>?

    #if DEBUG
    @State private var showsDebugSheet = false
    #endif

    init() { Theme.applyNavigationFonts() }

    var body: some View {
        TabView(selection: $tab) {
            Tab("Today", systemImage: "sun.max", value: AppTab.today) {
                TodayView(onOpen: { tab = $0 }, onSettings: { showSettings = true })
            }
            Tab("Plan", systemImage: "calendar", value: AppTab.plan) {
                WeekPlanView()
            }
            Tab("Recipes", systemImage: "book.pages", value: AppTab.recipes) {
                RecipeLibraryView()
            }
            Tab("Shopping", systemImage: "basket", value: AppTab.shopping) {
                ShoppingListView()
            }
            .badge(toBuy.count)
            Tab("Pantry", systemImage: "cabinet", value: AppTab.pantry) {
                PantryView()
            }
        }
        .sheet(isPresented: $showSettings) {
            SettingsView().themedRoot()
        }
        #if DEBUG
        .sheet(isPresented: $showsDebugSheet) {
            DebugSheet(name: UserDefaults.standard.string(forKey: "debugSheet") ?? "").themedRoot()
        }
        #endif
        .themedRoot()
        .onAppear {
            #if DEBUG
            SampleData.seedIfRequested(in: modelContext)
            if let initial = SampleData.initialTab { tab = initial }
            if UserDefaults.standard.bool(forKey: "debugSettings") { showSettings = true }
            if UserDefaults.standard.string(forKey: "debugSheet") != nil { showsDebugSheet = true }
            #endif
        }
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
}
