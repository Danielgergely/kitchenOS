//
//  DashboardView.swift
//  KitchenOS
//
//  Created by Daniel Gergely on 3/3/26.
//
import SwiftUI
import SwiftData

enum DashboardSlot: Codable, Equatable {
    case empty
    case widget(type: DashboardWidget, size: WidgetSize)
    case spanned
    
    var columnSpan: Int {
        if case .widget(_, let size) = self, size == .medium {
            return 2
        }
        return 1
    }
}

struct DashboardView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.horizontalSizeClass) private var sizeClass
    @ScaledMetric(relativeTo: .body) private var cardHeight = 148
    
    @Query private var allRecipes: [Recipe]
    @Query private var allMeals: [PlannedMeal]
    @Query(filter: #Predicate<ShoppingItem> { $0.isChecked == false })
    private var pendingShoppingItems: [ShoppingItem]
    @Query private var pantryItems: [PantryItem]
    @Query private var preferences: [UserPreferences]
    @Query private var members: [HouseholdMember]
    
    var isSidebarOpen: Bool
    @State private var widgetLayout: [DashboardSlot] = Array(repeating: .empty, count: 9)
    @State private var sidebarWidth: CGFloat = 320.0
    
    @AppStorage("dashboardLayout") var layoutData: Data = Data()
    @State private var showLayoutReset = false
    @State private var layoutSaveFailed = false
    
    @State private var selectedSlotIndex: Int?
    @State private var showingWidgetPicker = false
    @State private var isEditing = false
    
    private var isCompact: Bool { sizeClass == .compact }

    /// First run: a useful set instead of nine empty tiles.
    private static let defaultLayout: [DashboardSlot] = {
        let defaults: [DashboardWidget] = [.shopping, .useSoon, .leftoverScore, .highestRated, .mostCooked, .habits]
        var slots = [DashboardSlot](repeating: .empty, count: 9)
        for (i, widget) in defaults.enumerated() { slots[i] = .widget(type: widget, size: .small) }
        return slots
    }()

    var body: some View {
        Group {
            if isCompact { compactBody } else { regularBody }
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("Dashboard")
        .navigationBarTitleDisplayMode(isCompact ? .inline : .automatic)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button(isEditing ? "Done" : "Edit") { withAnimation { isEditing.toggle() } }
            }
        }
        .sheet(isPresented: $showingWidgetPicker) {
            WidgetSelectorSheet(showsSizePicker: !isCompact, hidden: isCompact ? placedWidgets : []) { selectedWidget, selectedSize in
                if isCompact {
                    addWidget(selectedWidget)
                } else if let index = selectedSlotIndex {
                    placeWidget(selectedWidget, size: selectedSize, at: index)
                }
            }
        }
        .onAppear(perform: loadLayout)
        .alert("Dashboard Reset", isPresented: $showLayoutReset) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Your saved dashboard layout could not be read, so it was reset.")
        }
        .alert("Layout Not Saved", isPresented: $layoutSaveFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Your dashboard changes could not be saved.")
        }
    }

    // MARK: - Compact: one column of full-width cards

    private var placedWidgets: Set<DashboardWidget> {
        Set(widgetLayout.compactMap { if case .widget(let type, _) = $0 { type } else { nil } })
    }

    private var compactBody: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                headerSection
                TodayWidget(meals: allMeals, isLandscape: false, isCompact: true)

                ForEach(Array(widgetLayout.enumerated()), id: \.offset) { index, slot in
                    if case .widget(let type, _) = slot {
                        renderWidget(type, size: .medium)
                            .frame(minHeight: cardHeight)
                            .contextMenu {
                                Button("Remove", systemImage: "minus.circle", role: .destructive) { removeWidget(at: index) }
                            }
                    }
                }

                if isEditing, placedWidgets.count < DashboardWidget.allCases.count {
                    Button {
                        showingWidgetPicker = true
                    } label: {
                        Label("Add Widget", systemImage: "plus")
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                }
            }
            .padding(16)
        }
    }

    private func addWidget(_ widget: DashboardWidget) {
        guard let index = widgetLayout.firstIndex(of: .empty) ?? widgetLayout.firstIndex(of: .spanned) else { return }
        placeWidget(widget, size: .small, at: index)
    }

    private func removeWidget(at index: Int) {
        if case .widget(_, .medium) = widgetLayout[index], index < 8, widgetLayout[index + 1] == .spanned {
            widgetLayout[index + 1] = .empty
        }
        widgetLayout[index] = .empty
        saveLayout()
    }

    // MARK: - Regular: Today beside/above a 3x3 grid

    private var regularBody: some View {
        GeometryReader { geo in
            let isLandscape = geo.size.width > geo.size.height
            let spacing: CGFloat = 16
            
            ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                headerSection
                
                let masterLayout = isLandscape ? AnyLayout(HStackLayout(spacing: spacing)) : AnyLayout(VStackLayout(spacing: spacing))
                
                masterLayout {
                    TodayWidget(meals: allMeals, isLandscape: isLandscape)
                        .frame(
                            width: isLandscape ? (geo.size.width - spacing) * 0.4 : nil,
                            height: nil
                        )
                        .fixedSize(horizontal: false, vertical: !isLandscape)
                    
                    Grid(horizontalSpacing: spacing, verticalSpacing: spacing) {
                        ForEach(0..<3, id: \.self) { row in
                            if isEditing || rowHasWidget(row) {
                            GridRow {
                                ForEach(0..<3, id: \.self) { col in
                                    let index = row * 3 + col
                                    let slot = widgetLayout[index]
                                    
                                    // Only render the view if it is NOT covered by a neighbor
                                    if slot != .spanned {
                                        widgetSlot(index: index, slot: slot)
                                            .gridCellColumns(slot.columnSpan)
                                    }
                                }
                            }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
                .frame(maxWidth: .infinity)
            }
            .padding(24)
            .frame(maxWidth: .infinity)
            }
        }
    }
    
    private func rowHasWidget(_ row: Int) -> Bool {
        (0..<3).contains { if case .widget = widgetLayout[row * 3 + $0] { true } else { false } }
    }

    // MARK: - Widget Slot Helper
    @ViewBuilder
    private func widgetSlot(index: Int, slot: DashboardSlot) -> some View {
        Group {
            switch slot {
            case .widget(let widgetType, let size):
                renderWidget(widgetType, size: size)
            case .empty, .spanned:
                if isEditing {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(Color(uiColor: .secondarySystemGroupedBackground))
                    .overlay {
                        Image(systemName: "plus")
                            .font(.largeTitle)
                            .foregroundStyle(.tertiary)
                            .accessibilityLabel("Add widget")
                    }
                    .shadow(color: .black.opacity(0.05), radius: 5, x: 0, y: 2)
                } else {
                    Color.clear
                }
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 220)
        .contentShape(Rectangle())
        .onTapGesture {
            guard isEditing else { return }
            selectedSlotIndex = index
            showingWidgetPicker = true
        }
        .contextMenu {
            if case .widget = slot {
                Button("Remove", systemImage: "minus.circle", role: .destructive) { removeWidget(at: index) }
            }
        }
    }

    @ViewBuilder
    private func renderWidget(_ type: DashboardWidget, size: WidgetSize) -> some View {
        switch type {
        case .mostCooked: MostCookedWidget(recipes: allRecipes, size: size)
        case .highestRated: HighestRatedWidget(recipes: allRecipes, size: size)
        case .habits: CookingHabitsWidget(meals: allMeals, size: size)
        case .shopping: ShoppingListWidget(items: pendingShoppingItems, size: size)
        case .totalRecipes: TotalRecipesWidget(recipeCount: allRecipes.count, size: size)
        case .leftoverScore:
            LeftoverScoreWidget(report: LeftoverReport.build(start: Date(), meals: allMeals, pantry: pantryItems,
                                                             recipes: allRecipes, preferences: preferences.first,
                                                             household: HouseholdStore.taste(members: members, meals: allMeals)),
                                size: size)
        case .useSoon:
            UseSoonWidget(items: PantryStock.useSoon(pantryItems), isPantryEmpty: pantryItems.isEmpty, size: size)
        case .household:
            HouseholdWidget(size: size)
        }
    }
    
    private func placeWidget(_ widget: DashboardWidget, size: WidgetSize, at index: Int) {
        let col = index % 3 // 0, 1, or 2
        
        if size == .medium {
            // Only allow medium if placed in column 0 or 1
            if col < 2 {
                widgetLayout[index] = .widget(type: widget, size: size)
                widgetLayout[index + 1] = .spanned // Consume the next slot!
            } else {
                // Not enough space, fallback to small
                widgetLayout[index] = .widget(type: widget, size: .small)
            }
        } else {
            widgetLayout[index] = .widget(type: widget, size: size)
            
            // Clean up: If we previously had a medium widget here, un-span the neighbor
            if index < 8 && widgetLayout[index + 1] == .spanned {
                widgetLayout[index + 1] = .empty
            }
        }
        saveLayout()
    }
    
    // MARK: - Layout Persistence
    private func saveLayout() {
        do {
            layoutData = try JSONEncoder().encode(widgetLayout)
        } catch {
            layoutSaveFailed = true
        }
    }
    
    private func loadLayout() {
        #if DEBUG
        if SampleData.screen == "householdWidget" {
            widgetLayout = Self.defaultLayout
            widgetLayout[0] = .widget(type: .household, size: isCompact ? .small : .medium)
            widgetLayout[1] = isCompact ? widgetLayout[1] : .spanned
            return
        }
        #endif
        guard !layoutData.isEmpty else {
            widgetLayout = Self.defaultLayout
            return
        }
        if let decoded = try? JSONDecoder().decode([DashboardSlot].self, from: layoutData), decoded.count == widgetLayout.count {
            widgetLayout = decoded
        } else {
            layoutData = Data()
            showLayoutReset = true
        }
    }
    
    // MARK: - Header
    private var headerSection: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text(Date().formatted(.dateTime.weekday(.wide).month().day()))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .textCase(.uppercase)
                
                Text("Good \(greeting), Chef")
                    .font(isCompact ? .title.weight(.bold) : .largeTitle.weight(.bold))
                    .accessibilityAddTraits(.isHeader)
            }
            Spacer()
        }
    }
    
    private var greeting: String {
        let hour = Calendar.current.component(.hour, from: Date())
        switch hour {
        case 0..<12: return "morning"
        case 12..<17: return "afternoon"
        default: return "evening"
        }
    }
}
