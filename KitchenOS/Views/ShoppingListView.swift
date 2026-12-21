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
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Query(sort: \ShoppingItem.createdAt, order: .forward) private var items: [ShoppingItem]

    @State private var planSummary: ShoppingListBuilder.Summary?
    @State private var showsAtHome = false

    private var progressText: String {
        let bought = toBuy.filter { $0.isChecked }.count
        return toBuy.isEmpty ? "" : "\(bought) of \(toBuy.count) bought"
    }

    private var isCompact: Bool { sizeClass == .compact }
    private var toBuy: [ShoppingItem] { items.filter { !$0.coveredByPantry } }

    /// Store-walk order: fresh first, then shelves, then everything else.
    private static let aisleOrder: [Category] = [.produce, .bakery, .diary, .meat, .seaFood, .deli, .frozenFoods,
                                                 .pastaRiceAndBeans, .breadsAndCerials, .cannedFoodsAndSoups, .bakingItems,
                                                 .oilsAndDressings, .saucesAndCondiments, .spicesAndSeasonings]

    private var sections: [(title: String, items: [ShoppingItem])] {
        let grouped = Dictionary(grouping: toBuy) { PantryExpiry.guessCategory($0.name) ?? .other }
        let ordered = grouped.keys.sorted { a, b in
            let ia = Self.aisleOrder.firstIndex(of: a) ?? Self.aisleOrder.count
            let ib = Self.aisleOrder.firstIndex(of: b) ?? Self.aisleOrder.count
            return ia == ib ? a.rawValue < b.rawValue : ia < ib
        }
        return ordered.map { ($0.rawValue, grouped[$0] ?? []) }
    }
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
                    ContentUnavailableView {
                        Label("Empty List", systemImage: "cart")
                    } description: {
                        Text("Add ingredients from your recipes to see them here.")
                    } actions: {
                        Button {
                            addFromPlan()
                        } label: {
                            Label("Add Meals from Plan", systemImage: "calendar.badge.plus")
                        }
                        .buttonStyle(.borderedProminent)
                    }
                } else {
                    ForEach(sections, id: \.title) { section in
                        Section(section.title) {
                            ForEach(section.items) { item in
                                row(item)
                            }
                        }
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
            .navigationSubtitle(progressText)
            .toolbar { listToolbar }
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


    @ToolbarContentBuilder
    private var listToolbar: some ToolbarContent {
                if isCompact {
                    ToolbarItem(placement: .primaryAction) {
                        Menu {
                            Button { addFromPlan() } label: {
                                Label("Add Meals from Plan", systemImage: "calendar.badge.plus")
                            }
                            if !items.isEmpty {
                                Button { toggleSelectAll() } label: {
                                    Label(allSelected ? "Deselect All" : "Select All",
                                          systemImage: allSelected ? "circle" : "checkmark.circle")
                                }
                                Button { combineDuplicates() } label: {
                                    Label("Combine Duplicates", systemImage: "arrow.triangle.merge")
                                }
                                Button { exportToReminders() } label: {
                                    Label("Export to Reminders", systemImage: "square.and.arrow.up")
                                }
                                Divider()
                                Button(role: .destructive) { clearCheckedItems() } label: {
                                    Label("Clear Checked", systemImage: "trash")
                                }
                            }
                        } label: {
                            Image(systemName: "ellipsis")
                        }
                        .accessibilityLabel("List actions")
                    }
                } else {
                ToolbarItemGroup(placement: .primaryAction) {
                    Button {
                        addFromPlan()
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
                            combineDuplicates()
                        } label: {
                            Label("Combine Duplicates", systemImage: "arrow.triangle.merge")
                        }

                        Button {
                            exportToReminders()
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
    }

    private func row(_ item: ShoppingItem) -> some View {
        Button {
            item.isChecked.toggle()
            pantry.syncCheckedShoppingItems([item], in: modelContext)
        } label: {
            HStack(spacing: 16) {
                Image(systemName: item.isChecked ? "checkmark.circle.fill" : "circle")
                    .font(.title2)
                    .foregroundStyle(item.isChecked ? Color.green : Color.secondary)
                    .frame(width: 32)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.name)
                        .font(.headline)
                        .strikethrough(item.isChecked)
                        .foregroundStyle(item.isChecked ? .secondary : .primary)
                    Text("\(item.amount, format: .number) \(item.unit.rawValue)")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .sensoryFeedback(.selection, trigger: item.isChecked)
        .swipeActions(edge: .trailing) {
            Button(role: .destructive) {
                modelContext.delete(item)
            } label: {
                Label("Delete", systemImage: "trash")
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityValue(item.isChecked ? "Bought" : "To buy")
        .accessibilityHint("Double tap to mark as \(item.isChecked ? "not bought" : "bought")")
    }

    private func addFromPlan() {
        withAnimation {
            planSummary = pantry.rebuildShoppingList(in: modelContext)
        }
    }

    private func combineDuplicates() {
        withAnimation(.spring()) {
            let removed = ShoppingListAggregator.consolidate(in: modelContext)
            HapticManager.notification(type: removed > 0 ? .success : .warning)
        }
    }

    private func exportToReminders() {
        Task {
            exportResult = await RemindersService.shared.exportToReminders(items: toBuy)
            showExportAlert = true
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
