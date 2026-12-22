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
    @State private var isWide = false
    @Query(sort: \ShoppingItem.createdAt, order: .forward) private var items: [ShoppingItem]

    @State private var planSummary: ShoppingListBuilder.Summary?
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var showsAtHome = false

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
    @State private var confirmsClear = false

    private var allSelected: Bool {
        !toBuy.isEmpty && toBuy.allSatisfy { $0.isChecked }
    }
    
    var body: some View {
        NavigationStack {
            Group {
                if items.isEmpty {
                    ContentUnavailableView {
                        Label("Nothing to Buy", systemImage: "basket")
                    } description: {
                        Text("Add ingredients from your recipes to see them here.")
                    } actions: {
                        Button { addFromPlan() } label: { Label("Add Meals from Plan", systemImage: "calendar.badge.plus") }
                            .buttonStyle(.blockCompact)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if isWide {
                    HStack(alignment: .top, spacing: 12) {
                        progressBlock(isTall: true).frame(width: 300).padding(.leading, 16).padding(.top, 8)
                        list
                    }
                    .frame(maxWidth: 1180)
                    .frame(maxWidth: .infinity)
                } else {
                    list
                }
            }
            .themedGround()
            .onGeometryChange(for: Bool.self) { $0.size.width >= 700 } action: { isWide = $0 }
            .navigationTitle("Shopping")
            .navigationBarTitleDisplayMode(.large)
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
            .confirmationDialog("Clear the whole list?", isPresented: $confirmsClear, titleVisibility: .visible) {
                Button("Clear List", role: .destructive) {
                    withAnimation { items.forEach(modelContext.delete) }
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


    private var list: some View {
        List {
            if !isWide {
                progressBlock(isTall: false)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }
            ForEach(sections, id: \.title) { section in
                Section {
                    ForEach(section.items) { row($0) }
                } header: {
                    Text(section.title).font(.block(.subheadline, .bold)).foregroundStyle(Theme.muted).textCase(nil)
                }
                .listRowBackground(Theme.card)
            }
            if !atHome.isEmpty {
                Section {
                    DisclosureGroup(isExpanded: $showsAtHome) {
                        ForEach(atHome) { item in
                            LabeledContent(item.name, value: item.unit.quantity(item.amount))
                        }
                        .onDelete { deleteItems(offsets: $0, from: atHome) }
                    } label: {
                        Text("Already at home (\(atHome.count))").font(.block(.body, .bold))
                    }
                }
                .listRowBackground(Theme.card)
            }
        }
        .listSectionSpacing(14)
        .scrollContentBackground(.hidden)
    }

    /// "8 to go" with the bar; beside the list on wide screens.
    private func progressBlock(isTall: Bool) -> some View {
        let left = toBuy.filter { !$0.isChecked }.count
        let bought = toBuy.count - left
        return VStack(alignment: .leading, spacing: 10) {
            Text(left == 0 ? "All done" : "\(left) to go")
                .font(.block(.largeTitle, .black))
                .contentTransition(.numericText())
            BlockProgress(value: toBuy.isEmpty ? 1 : Double(bought) / Double(toBuy.count))
            Text("\(bought) of \(toBuy.count) bought").font(.block(.subheadline, .bold))
        }
        .foregroundStyle(Theme.onBright)
        .padding(20)
        .frame(maxWidth: .infinity, minHeight: isTall ? 240 : nil, alignment: .bottomLeading)
        .fixedSize(horizontal: false, vertical: true)
        .background(Theme.green, in: RoundedRectangle(cornerRadius: 32, style: .continuous))
        .animation(.snappy, value: left)
        .accessibilityElement(children: .combine)
    }

    @ToolbarContentBuilder
    private var listToolbar: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            Button("Add Meals from Plan", systemImage: "calendar.badge.plus") { addFromPlan() }
        }
        if !items.isEmpty {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button { toggleSelectAll() } label: {
                        Label(allSelected ? "Deselect All" : "Select All", systemImage: allSelected ? "circle" : "checkmark.circle")
                    }
                    Button("Combine Duplicates", systemImage: "arrow.triangle.merge") { combineDuplicates() }
                    Button("Export to Reminders", systemImage: "square.and.arrow.up") { exportToReminders() }
                    Divider()
                    Button("Clear Checked", systemImage: "trash", role: .destructive) { clearCheckedItems() }
                    Button("Clear List", systemImage: "trash.slash", role: .destructive) { confirmsClear = true }
                } label: {
                    Label("List actions", systemImage: "ellipsis")
                }
            }
        }
    }

    private func row(_ item: ShoppingItem) -> some View {
        Button {
            item.isChecked.toggle()
            pantry.syncCheckedShoppingItems([item], in: modelContext)
        } label: {
            HStack(spacing: 14) {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(item.isChecked ? Theme.green : Color.clear)
                    .strokeBorder(item.isChecked ? Theme.green : Theme.outline, lineWidth: 2.5)
                    .frame(width: 30, height: 30)
                    .overlay {
                        if item.isChecked { Image(systemName: "checkmark").font(.subheadline.weight(.black)).foregroundStyle(Theme.onBright) }
                    }
                let texts = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout(spacing: 8))
                texts {
                    Text(item.name)
                        .font(.block(.body, .bold))
                        .strikethrough(item.isChecked)
                        .foregroundStyle(item.isChecked ? Theme.muted : Theme.ink)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(item.unit.quantity(item.amount))
                        .font(.block(.subheadline, .medium))
                        .foregroundStyle(Theme.muted)
                }
            }
            .frame(minHeight: 48)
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
