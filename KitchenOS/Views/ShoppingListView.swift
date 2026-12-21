//
//  ShoppingListView.swift
//  KitchenOS
//
//  Created by Daniel Gergely on 3/3/26.
//
import SwiftUI
import SwiftData
internal import EventKit

struct ShoppingListView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(PantryService.self) private var pantry
    @Query(sort: \ShoppingItem.createdAt, order: .forward) private var items: [ShoppingItem]

    @State private var planSummary: ShoppingListBuilder.Summary?
    @State private var showsAtHome = false

    private var toBuy: [ShoppingItem] { items.filter { !$0.coveredByPantry } }
    private var atHome: [ShoppingItem] { items.filter(\.coveredByPantry) }

    @State private var exportResult: RemindersService.ExportResult?
    @State private var showExportAlert = false

    private var allSelected: Bool {
        !toBuy.isEmpty && toBuy.allSatisfy { $0.isChecked }
    }
    
    var body: some View {
        NavigationStack {
            List {
                if items.isEmpty {
                    ContentUnavailableView(
                        "Empty List",
                        systemImage: "cart",
                        description: Text("Add ingredients from your recipes to see them here.")
                    )
                } else {
                    Section {
                        ForEach(toBuy) { item in
                            HStack(spacing: 16) {
                                Button {
                                    item.isChecked.toggle()
                                    pantry.syncCheckedShoppingItems([item], in: modelContext)
                                    HapticManager.impact(style: .light)
                                } label: {
                                    Image(systemName: item.isChecked ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(item.isChecked ? .green : .secondary)
                                        .font(.title2)
                                }
                                .buttonStyle(.plain)
                                
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.name)
                                        .font(.headline)
                                        .strikethrough(item.isChecked)
                                        .foregroundStyle(item.isChecked ? .secondary : .primary)
                                    
                                    Text("\(item.amount, format: .number) \(item.unit.rawValue)")
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                }
                                
                                Spacer()
                            }
                            .padding(.vertical, 4)
                        }
                        .onDelete { deleteItems(offsets: $0, from: toBuy) }
                    } header: {
                        Text("\(toBuy.count) Items")
                    }

                    if !atHome.isEmpty {
                        Section {
                            DisclosureGroup("Already at home (\(atHome.count))", isExpanded: $showsAtHome) {
                                ForEach(atHome) { item in
                                    LabeledContent(item.name, value: "\(item.amount.formatted()) \(item.unit.rawValue)")
                                }
                                .onDelete { deleteItems(offsets: $0, from: atHome) }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Shopping List")
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    Button {
                        withAnimation {
                            planSummary = pantry.rebuildShoppingList(in: modelContext)
                        }
                    } label: {
                        Label("Add Meals from Plan", systemImage: "calendar.badge.plus")
                    }

                    if !items.isEmpty {
                        Button {
                            toggleSelectAll()
                        } label: {
                            Label(allSelected ? "Deselect All" : "Select All",
                                  systemImage: allSelected ? "checkmark.circle.badge.xmark" : "checkmark.circle.badge.questionmark")
                        }
                        Button {
                            withAnimation(.spring()) {
                                let removed = ShoppingListAggregator.consolidate(in: modelContext)
                                HapticManager.notification(type: removed > 0 ? .success : .warning)
                            }
                        } label: {
                            Label("Combine Duplicates", systemImage: "arrow.triangle.merge")
                        }

                        Button {
                            Task {
                                exportResult = await RemindersService.shared.exportToReminders(items: toBuy)
                                showExportAlert = true
                            }
                        } label: {
                            Label("Export", systemImage: "square.and.arrow.up")
                        }

                        Button(role: .destructive) {
                            clearCheckedItems()
                        } label: {
                            Label("Clear Checked", systemImage: "trash")
                        }
                    }
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .EKEventStoreChanged)) { _ in
                Task { @MainActor in
                    let checked = RemindersService.shared.syncItemsWithReminders(items: items)
                    pantry.syncCheckedShoppingItems(checked, in: modelContext)
                }
            }
            .onAppear {
                Task { @MainActor in
                    let checked = RemindersService.shared.syncItemsWithReminders(items: items)
                    pantry.syncCheckedShoppingItems(checked, in: modelContext)
                }
            }
            .alert("Added from the week plan", isPresented: Binding(
                get: { planSummary != nil },
                set: { if !$0 { planSummary = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                if let planSummary {
                    Text("\(planSummary.toBuy) to buy, \(planSummary.atHome) already at home.")
                }
            }
            .alert(exportResult?.alertTitle ?? "", isPresented: $showExportAlert) {
                Button("OK", role: .cancel) {}
                if exportResult == .accessDenied {
                    Button("Open Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    }
                }
            } message: {
                Text(exportResult?.alertMessage ?? "")
            }
        }
    }


    private func toggleSelectAll() {
            let shouldSelect = !allSelected
            withAnimation {
                for item in toBuy {
                    item.isChecked = shouldSelect
                }
            }
            pantry.syncCheckedShoppingItems(toBuy, in: modelContext)
            HapticManager.impact(style: .medium)
        }
    
    private func deleteItems(offsets: IndexSet, from list: [ShoppingItem]) {
        for index in offsets {
            modelContext.delete(list[index])
        }
    }
    
    private func clearCheckedItems() {
        withAnimation {
            for item in items where item.isChecked {
                modelContext.delete(item)
            }
        }
    }
}
