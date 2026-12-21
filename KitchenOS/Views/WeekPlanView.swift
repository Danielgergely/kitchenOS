//
//  WeekPlanView.swift
//  KitchenOS
//
//  Created by Daniel Gergely on 2/16/26.
//
import SwiftUI
import SwiftData
import CloudKit

enum ViewMode: Int, CaseIterable {
    case day = 1
    case threeDay = 3
    case week = 7

    var title: String {
        switch self {
        case .day: return "1 Day"
        case .threeDay: return "3 Days"
        case .week: return "Week"
        }
    }
}

enum PlanSource: String {
    case mine, shared
}

struct WeekPlanView: View {
    @Environment(\.modelContext) public var modelContext
    @Environment(SharedPlanService.self) private var sharedPlan
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Query private var days: [Day]
    @Query private var allRecipes: [Recipe]

    let coordinator = CloudKitSharingCoordinator.shared

    @State private var baseDate = Date()
    @State private var selectedPage: Int = 0
    @State private var viewMode: ViewMode = .week
    /// Compact width: the shown day, in days from today.
    @State private var dayOffset = 0

    // Persisted across launches so the chosen view (My Plan / Shared) sticks.
    @AppStorage("weekPlan.planSource") private var planSourceRaw: String = PlanSource.mine.rawValue
    private var planSource: PlanSource {
        get { PlanSource(rawValue: planSourceRaw) ?? .mine }
        nonmutating set { planSourceRaw = newValue.rawValue }
    }

    @State private var showSharingSheet = false

    // Centralized presentation state for My Plan
    @State private var recipeToNavigate: Recipe?
    @State private var mealForNotes: PlannedMeal?
    @State private var mealForVote: PlannedMeal?
    @State private var isShowingRecipePicker = false
    @State private var selectedMealTypeForPicker: MealType?
    @State private var selectedDateForPicker: Date?

    // Presentation state for Shared Plan recipe picker
    @State private var isShowingSharedRecipePicker = false
    @State private var sharedMealToEdit: SharedMealEntry?
    @State private var sharedMealToVote: SharedMealEntry?

    @Environment(PantryService.self) private var pantry
    @State private var cookedMessage: String?
    @State private var cookedToastTask: Task<Void, Never>?

    @ToolbarContentBuilder
    private var regularToolbar: some ToolbarContent {
            ToolbarItem(placement: .topBarLeading) {
                // Falls back to menus when the detail column is narrow (Split View, Slide Over).
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { viewModePicker.pickerStyle(.segmented).frame(width: 200); planPicker(segmented: true).frame(width: 170) }
                    HStack(spacing: 8) { viewModePicker.pickerStyle(.menu); planPicker(segmented: false) }
                }
                .buttonStyle(.plain)
            }
            .sharedBackgroundVisibility(.hidden)

            ToolbarItem(placement: .topBarTrailing) {
                HStack(spacing: 20) {
                    // Sharing icon is always visible — tapping opens SharingSheet.
                    Button {
                        showSharingSheet = true
                    } label: {
                        Image(systemName: isInSharedPlan ? "person.2.fill" : "person.2")
                            .foregroundStyle(planSource == .shared ? .blue : .primary)
                    }
                    Button(action: { moveTime(by: -1) } ) {
                        Image(systemName: "chevron.left")
                    }
                    Button("Today") {
                        withAnimation {
                            baseDate = Date()
                            selectedPage = 0
                        }
                    }
                    Button(action: { moveTime(by: 1) } ) {
                        Image(systemName: "chevron.right")
                    }
                }
            }
    }

    @ToolbarContentBuilder
    private var compactToolbar: some ToolbarContent {
        if isInSharedPlan {
            ToolbarItem(placement: .principal) {
                planPicker(segmented: true)
                    .frame(maxWidth: 220)
            }
        }
        ToolbarItem(placement: .topBarTrailing) {
            Button {
                withAnimation(reduceMotion ? nil : .spring(duration: 0.35, bounce: 0)) { dayOffset = 0 }
            } label: {
                Text("Today")
            }
            .disabled(dayOffset == 0)
        }
        ToolbarItem(placement: .topBarTrailing) {
            Button {
                showSharingSheet = true
            } label: {
                Image(systemName: isInSharedPlan ? "person.2.fill" : "person.2")
            }
            .accessibilityLabel("Share plan")
        }
    }

    private var viewModePicker: some View {
        Picker("View", selection: $viewMode) {
            ForEach(ViewMode.allCases, id: \.self) { mode in
                Text(mode.title).tag(mode)
            }
        }
    }

    // Toggle for participants (accepted share) and owners (created a share).
    // Owner's plan IS the shared plan, but the toggle lets them confirm what others see.
    @ViewBuilder
    private func planPicker(segmented: Bool) -> some View {
        if isInSharedPlan {
            Picker("Plan", selection: planSourceBinding) {
                Text("My Plan").tag(PlanSource.mine)
                Text("Shared").tag(PlanSource.shared)
            }
            .pickerStyle(.segmented)
        }
    }

    private var isCompact: Bool { sizeClass == .compact }

    var body: some View {
        Group {
            if isCompact { compactContent } else { regularContent }
        }
        .overlay(alignment: .bottom) {
            if let cookedMessage {
                CookedToast(message: cookedMessage) {
                    pantry.undoCook(in: modelContext)
                    dismissCookedToast()
                }
                .padding(.bottom, 24)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .navigationTitle((isCompact ? shownDate : headerDate).formatted("MMMM yyyy"))
        .sheet(item: $recipeToNavigate) { recipe in
            RecipeDetailView(recipe: recipe)
        }
        .sheet(item: $mealForNotes) { meal in
            MealNotesSheet(meal: meal)
        }
        .sheet(item: $mealForVote) { meal in
            MealVoteSheet(meal: meal)
        }
        // My Plan recipe picker
        .sheet(isPresented: $isShowingRecipePicker) {
            RecipePickerSheet(
                onSelectRecipe: { recipe in
                    if let type = selectedMealTypeForPicker, let date = selectedDateForPicker {
                        assignRecipeToPlan(recipe: recipe, type: type, date: date)
                    }
                },
                onSelectCustomMeal: { title, cookingType in
                    if let type = selectedMealTypeForPicker, let date = selectedDateForPicker {
                        assignCustomMealToPlan(title: title, type: type, cookingType: cookingType, date: date)
                    }
                }
            )
            .presentationDetents([.medium, .large])
        }
        // Shared Plan recipe picker — writes to CloudKit shared zone
        .sheet(isPresented: $isShowingSharedRecipePicker) {
            RecipePickerSheet(
                onSelectRecipe: { recipe in
                    if let type = selectedMealTypeForPicker, let date = selectedDateForPicker {
                        let snapshot = DataExchangeService.snapshotRecipe(recipe)
                        Task { await sharedPlan.addMeal(date: date, mealType: type, title: recipe.title, notes: "", recipeData: snapshot, isOwner: isSharedPlanOwner) }
                    }
                },
                onSelectCustomMeal: { title, cookingType in
                    if let type = selectedMealTypeForPicker, let date = selectedDateForPicker {
                        let displayTitle = title.isEmpty ? cookingType.rawValue : title
                        Task { await sharedPlan.addMeal(date: date, mealType: type, title: displayTitle, notes: "", recipeData: nil, isOwner: isSharedPlanOwner) }
                    }
                }
            )
            .presentationDetents([.medium, .large])
        }
        // Sharing management sheet — dedicated view for both owners and participants
        .sheet(isPresented: $showSharingSheet) {
            SharingSheet(coordinator: coordinator)
        }
        .toolbar {
            if isCompact { compactToolbar } else { regularToolbar }
        }
        .onChange(of: viewMode) { _, _ in
            baseDate = headerDate
            selectedPage = 0
        }
        .onChange(of: planSourceRaw) { _, _ in
            if planSource == .shared {
                Task { await refreshSharedPlan() }
            }
        }
        .onChange(of: isInSharedPlan) { _, inPlan in
            if !inPlan { planSource = .mine }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active && planSource == .shared && isInSharedPlan {
                Task { await refreshSharedPlan() }
            }
        }
        .sheet(item: $sharedMealToVote) { entry in
            SharedMealVoteSheet(entryID: entry.id, isOwner: isSharedPlanOwner)
        }
        .sheet(item: $sharedMealToEdit) { entry in
            SharedMealEditSheet(entry: entry) { edit in
                Task { await sharedPlan.updateMeal(id: entry.id, edit: edit, isOwner: isSharedPlanOwner) }
            }
        }
        .alert(
            "Shared Plan",
            isPresented: Binding(
                get: { sharedPlan.lostAccessMessage != nil },
                set: { if !$0 { sharedPlan.dismissLostAccessMessage() } }
            )
        ) {
            Button("OK", role: .cancel) { sharedPlan.dismissLostAccessMessage() }
        } message: {
            Text(sharedPlan.lostAccessMessage ?? "")
        }
        .onAppear {
            #if DEBUG
            if SampleData.screen == "vote", let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: today) {
                mealForVote = plan(for: yesterday)?.meal(for: .dinner)
            }
            if SampleData.screen == "pastDay" { dayOffset = -2 }
            #endif
            Task {
                await coordinator.refreshExistingShare()
                // Restore: if a shared view was persisted but no share exists, fall back.
                if planSource == .shared && !isInSharedPlan {
                    planSource = .mine
                } else if planSource == .shared {
                    // Refresh the persisted shared view in the background.
                    await refreshSharedPlan()
                }
            }
        }
    }

    @ViewBuilder
    private var sharedBanners: some View {
            // Loading / error feedback for shared plan mode.
        // Only show the spinner on a true cold load (no cached meals) — when meals
        // are already on screen we refresh silently in the background.
        if planSource == .shared && isInSharedPlan {
            if sharedPlan.isLoading && sharedPlan.meals.isEmpty {
                HStack(spacing: 8) {
                    ProgressView().scaleEffect(0.8)
                    Text("Loading shared plan…").font(.caption).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
                .background(.bar)
            } else if let err = sharedPlan.error {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    Text(err).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    Spacer()
                    Button("Retry") {
                        Task { await refreshSharedPlan() }
                    }
                    .font(.caption.bold())
                }
                .padding(.horizontal)
                .padding(.vertical, 6)
                .background(Color.orange.opacity(0.1))
            }
        }

    }

    private var regularContent: some View {
        VStack(spacing: 0) {
            sharedBanners

            if planSource == .mine || !isInSharedPlan, let start = leftoverWindowStart {
                FairnessHintView { recipe, slot in
                    withAnimation(.spring()) {
                        assignRecipeToPlan(recipe: recipe, type: slot.type, date: slot.date)
                    }
                }
                LeftoversPanel(start: start) { recipe, slot in
                    withAnimation(.spring()) {
                        assignRecipeToPlan(recipe: recipe, type: slot.type, date: slot.date)
                    }
                }
            }

            GeometryReader { geometry in
                let columnSpacing: CGFloat = 4
                let totalSpacing = columnSpacing * CGFloat(viewMode.rawValue - 1)
                let availableSpace = geometry.size.width - totalSpacing - 16
                let calculatedWidth = availableSpace / CGFloat(viewMode.rawValue)
                let columnWidth = viewMode == .week ? max(calculatedWidth, 160) : calculatedWidth

                TabView(selection: $selectedPage) {
                    ForEach(-50...50, id: \.self) { pageOffset in
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: columnSpacing) {
                                ForEach(dates(for: pageOffset), id: \.self) { date in
                                    columnView(for: date)
                                        .frame(width: columnWidth)
                                }
                            }
                            .padding(.horizontal, 8)
                            .frame(minWidth: geometry.size.width)
                        }
                        .tag(pageOffset)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .padding(.top, 4)
                .background(Color(uiColor: .systemGroupedBackground))
            }
        }
    }

    // MARK: Compact: one day per page

    private var today: Date { Calendar.current.startOfDay(for: Date()) }

    private func day(at offset: Int) -> Date {
        Calendar.current.date(byAdding: .day, value: offset, to: today) ?? today
    }

    private var shownDate: Date { day(at: dayOffset) }

    private var compactContent: some View {
        VStack(spacing: 0) {
            sharedBanners
            WeekStrip(selected: shownDate, mealTypes: mealTypes(on:)) { date in
                let days = Calendar.current.dateComponents([.day], from: today, to: Calendar.current.startOfDay(for: date)).day ?? 0
                withAnimation(reduceMotion ? nil : .spring(duration: 0.35, bounce: 0)) { dayOffset = days }
            }
            TabView(selection: $dayOffset) {
                ForEach(-120...120, id: \.self) { offset in
                    dayPage(offset)
                        .tag(offset)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
        }
        .background(Color(uiColor: .systemGroupedBackground))
    }

    private func dayPage(_ offset: Int) -> some View {
        let date = day(at: offset)
        return ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                Text(date.formatted("EEEE, d MMMM"))
                    .font(.title2.weight(.bold))
                    .accessibilityAddTraits(.isHeader)
                if planSource == .mine || !isInSharedPlan, date == today {
                    FairnessHintView(isCard: true) { recipe, slot in
                        withAnimation(.spring()) {
                            assignRecipeToPlan(recipe: recipe, type: slot.type, date: slot.date)
                        }
                    }
                }
                columnView(for: date, isPage: true)
                if planSource == .mine || !isInSharedPlan, date >= today {
                    LeftoversPanel(start: date, isCard: true) { recipe, slot in
                        withAnimation(.spring()) {
                            assignRecipeToPlan(recipe: recipe, type: slot.type, date: slot.date)
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
    }

    /// Slots filled on a day, for the dots in the week strip.
    private func mealTypes(on date: Date) -> [MealType] {
        if planSource == .shared && isInSharedPlan {
            let types = sharedPlan.meals.filter { Calendar.current.isDate($0.date, inSameDayAs: date) }.map(\.mealType)
            return MealType.allCases.filter(types.contains)
        }
        let day = plan(for: date)
        return MealType.allCases.filter { day?.meal(for: $0) != nil }
    }

    // Bridges the persisted raw string to the Picker's PlanSource selection.
    private var planSourceBinding: Binding<PlanSource> {
        Binding(get: { planSource }, set: { planSource = $0 })
    }

    private func refreshSharedPlan() async {
        await sharedPlan.refresh(isOwner: isSharedPlanOwner)
    }

    // Ownership lives on the coordinator so the week plan and the meal planner agree.
    var isSharedPlanOwner: Bool { coordinator.ownsSharedPlan }
    var isInSharedPlan: Bool { coordinator.isInSharedPlan }

    @ViewBuilder
    func columnView(for date: Date, isPage: Bool = false) -> some View {
        if planSource == .shared && isInSharedPlan {
            SharedDayColumn(
                date: date,
                sharedMeals: sharedPlan.meals.filter { Calendar.current.isDate($0.date, inSameDayAs: date) },
                isOwner: isSharedPlanOwner,
                isPage: isPage,
                onOpenRecipe: { entry in openSharedRecipe(entry) },
                onEdit: { sharedMealToEdit = $0 },
                onVote: { sharedMealToVote = $0 },
                onPickerTapped: { type, pickerDate in
                    selectedMealTypeForPicker = type
                    selectedDateForPicker = pickerDate
                    isShowingSharedRecipePicker = true
                }
            )
        } else {
            DayColumn(
                date: date,
                plan: plan(for: date),
                getPlan: { queryDate in plan(for: queryDate) },
                isPage: isPage,
                onRecipeTapped: { recipeToNavigate = $0 },
                onNotesTapped: { mealForNotes = $0 },
                onCooked: { markCooked($0) },
                onVote: { mealForVote = $0 },
                onPickerTapped: { type, pickerDate in
                    selectedMealTypeForPicker = type
                    selectedDateForPicker = pickerDate
                    isShowingRecipePicker = true
                }
            )
        }
    }

    private func markCooked(_ meal: PlannedMeal) {
        guard let record = pantry.cook(meal, in: modelContext) else { return }
        pantry.rescheduleExpiryReminders(in: modelContext)
        HapticManager.notification(type: .success)
        withAnimation(.spring()) {
            cookedMessage = record.summary ?? "Marked as cooked. Nothing was in the pantry."
        }
        cookedToastTask?.cancel()
        cookedToastTask = Task {
            try? await Task.sleep(for: .seconds(6))
            guard !Task.isCancelled else { return }
            dismissCookedToast()
        }
    }

    private func dismissCookedToast() {
        cookedToastTask?.cancel()
        withAnimation(.spring()) { cookedMessage = nil }
        pantry.clearUndo()
    }

    /// The leftover panel looks 7 days ahead from today, or from the shown week when it's later; nil for past weeks.
    var leftoverWindowStart: Date? {
        let today = Calendar.current.startOfDay(for: Date())
        let visible = dates(for: selectedPage).map { Calendar.current.startOfDay(for: $0) }
        guard let first = visible.first, let last = visible.last, last >= today else { return nil }
        return max(first, today)
    }

    func plan(for date: Date) -> Day? {
        RecordDeduplicator.canonicalDay(in: days, for: date)
    }

    /// Opens a recipe planned in the shared view. Prefers a local copy (so editing/cooking
    /// mode work); otherwise builds a transient, read-only recipe from the shared snapshot.
    func openSharedRecipe(_ entry: SharedMealEntry) {
        guard let transfer = TransferRecipe.decode(from: entry.sharedRecipeData) else { return }

        if let local = allRecipes.first(where: { $0.id == transfer.id || $0.sourceRecipeId == transfer.id }) {
            recipeToNavigate = local
            return
        }
        // No local copy — show a transient, read-only recipe built from the snapshot.
        // Shared snapshots carry no photo, only the meal's thumbnail.
        let recipe = transfer.makeRecipe()
        if recipe.image == nil { recipe.image = entry.imageData }
        recipeToNavigate = recipe
    }

    var headerDate: Date {
        if viewMode == .week {
            return Calendar.current.date(byAdding: .weekOfYear, value: selectedPage, to: baseDate) ?? baseDate
        } else {
            return Calendar.current.date(byAdding: .day, value: selectedPage * viewMode.rawValue, to: baseDate) ?? baseDate
        }
    }

    func dates(for page: Int) -> [Date] {
        if viewMode == .week {
            let shiftedDate = Calendar.current.date(byAdding: .weekOfYear, value: page, to: baseDate) ?? baseDate
            let startOfWeek = Calendar.current.dateInterval(of: .weekOfYear, for: shiftedDate)?.start ?? shiftedDate
            return (0..<7).compactMap { dayOffset in
                Calendar.current.date(byAdding: .day, value: dayOffset, to: startOfWeek)
            }
        } else {
            let pageBaseDate = Calendar.current.date(byAdding: .day, value: page * viewMode.rawValue, to: baseDate) ?? baseDate
            return (0..<viewMode.rawValue).compactMap { dayOffset in
                Calendar.current.date(byAdding: .day, value: dayOffset, to: pageBaseDate)
            }
        }
    }

    func moveTime(by steps: Int) {
        withAnimation(.easeInOut) {
            selectedPage += steps
        }
    }

    func assignRecipeToPlan(recipe: Recipe, type: MealType, date: Date) {
        MealSlotEditor.assign(recipe: recipe, snapshot: DataExchangeService.planSnapshot(recipe), type: type,
                              date: date, days: days, in: modelContext)
    }

    func assignCustomMealToPlan(title: String, type: MealType, cookingType: CookingType, date: Date) {
        MealSlotEditor.assignCustom(title: title, cookingType: cookingType, type: type, date: date, days: days,
                                    in: modelContext)
    }
}

// MARK: - My Plan column (SwiftData-backed)

struct DayColumn: View {
    @Environment(\.modelContext) private var modelContext
    @Query private var allRecipes: [Recipe]

    let date: Date
    let plan: Day?

    let getPlan: (Date) -> Day?

    @State private var expandedSlots: Set<MealType> = []
    @State private var mealPendingDelete: PlannedMeal?

    /// Compact width: all four slots as full-width cards, no column chrome.
    var isPage = false

    let onRecipeTapped: (Recipe) -> Void
    let onNotesTapped: (PlannedMeal) -> Void
    let onCooked: (PlannedMeal) -> Void
    let onVote: (PlannedMeal) -> Void
    let onPickerTapped: (MealType, Date) -> Void

    @Query private var members: [HouseholdMember]

    // MARK: - Save to Library

    /// Copies the recipe snapshot from a shared plan meal into the user's own library.
    /// Duplicate detection: if sourceRecipeId already matches an existing recipe, skip save.
    private func saveToLibrary(meal: PlannedMeal) {
        guard let transfer = TransferRecipe.decode(from: meal.sharedRecipeData),
              !hasLocalCopy(of: transfer)
        else { return }

        modelContext.insert(transfer.makeRecipe())
    }

    /// Returns true when the user already has a copy of the recipe from this meal.
    private func isAlreadySaved(meal: PlannedMeal) -> Bool {
        guard let transfer = TransferRecipe.decode(from: meal.sharedRecipeData) else { return false }
        return hasLocalCopy(of: transfer)
    }

    private func hasLocalCopy(of transfer: TransferRecipe) -> Bool {
        allRecipes.contains { $0.sourceRecipeId == transfer.id || $0.id == transfer.id }
    }

    var body: some View {
        layout
        .confirmationDialog(
            "Remove \(mealPendingDelete?.displayTitle ?? "meal") from the plan?",
            isPresented: Binding(
                get: { mealPendingDelete != nil },
                set: { if !$0 { mealPendingDelete = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Remove", role: .destructive) {
                guard let meal = mealPendingDelete else { return }
                let type = meal.type
                PantryService.shared.mealWillBeDeleted(meal)
                withAnimation(.spring()) {
                    modelContext.delete(meal)
                    expandedSlots.remove(type)
                }
            }
        }
    }

    @ViewBuilder
    private var layout: some View {
        if isPage {
            VStack(alignment: .leading, spacing: 20) {
                ForEach(MealType.allCases, id: \.self) { type in
                    VStack(alignment: .leading, spacing: 8) {
                        SlotLabel(type: type)
                        if let meal = plan?.meal(for: type) {
                            slot(for: type)
                            if MealTiming.hasHappened(type, on: date), HouseholdStore.resolvedVotes(meal).isEmpty {
                                HowWasItRow { onVote(meal) }
                            }
                        } else {
                            EmptySlotCard(slot: type) { onPickerTapped(type, date) }
                        }
                    }
                }
            }
        } else {
            VStack(spacing: 4) {
                DayColumnHeader(date: date)

                slot(for: .breakfast, isCollapsible: true)
                slot(for: .lunch)
                slot(for: .dinner)
                slot(for: .snack, isCollapsible: true, expandUp: true)
            }
            .padding(4)
            .background(Color(uiColor: .systemBackground))
            .clipShape(RoundedRectangle(cornerRadius: 12))
        }
    }

    @ViewBuilder
    func slot(for type: MealType, isCollapsible: Bool = false, expandUp: Bool = false) -> some View {
        let plannedMeal = plan?.meal(for: type)
        let hasMeal = plannedMeal != nil
        let isExpanded = expandedSlots.contains(type)

        let leftoverImage: Data? = {
            guard plannedMeal?.cookingType == .leftovers else { return nil }
            guard let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: date),
                  let yesterdayPlan = getPlan(yesterday) else { return nil }
            return yesterdayPlan.meal(for: .dinner)?.recipe?.image
                ?? yesterdayPlan.meal(for: .lunch)?.recipe?.image
        }()

        if isCollapsible && !hasMeal && !isExpanded {
            CollapsedSlotButton(type: type) {
                _ = withAnimation(.spring()) { expandedSlots.insert(type) }
            }
        } else {
            MealSlotView(
                title: type.rawValue,
                meal: plannedMeal,
                expandUp: expandUp,
                onTap: {
                    if let recipe = plannedMeal?.recipe {
                        onRecipeTapped(recipe)
                    } else {
                        onPickerTapped(type, date)
                    }
                },
                onDelete: {
                    mealPendingDelete = plannedMeal
                },
                onNotes: {
                    if let mealToNote = plannedMeal {
                        onNotesTapped(mealToNote)
                    }
                },
                onCloseEmpty: isCollapsible ? {
                    withAnimation(.spring()) {
                        _ = expandedSlots.remove(type)
                    }
                } : nil,
                onSaveToLibrary: plannedMeal.flatMap { meal -> (() -> Void)? in
                    guard meal.sharedRecipeData != nil, !isAlreadySaved(meal: meal) else { return nil }
                    return { saveToLibrary(meal: meal) }
                },
                isAlreadySaved: plannedMeal.map { isAlreadySaved(meal: $0) } ?? false,
                onCooked: plannedMeal.flatMap { meal -> (() -> Void)? in
                    PantryService.shared.canCook(meal) ? { onCooked(meal) } : nil
                },
                leftoverImageData: leftoverImage,
                onMakesExtra: { planLeftoversTomorrow(after: type) },
                isCompact: isPage,
                members: members,
                onVote: plannedMeal.flatMap { meal -> (() -> Void)? in
                    MealTiming.isVotable(on: date) ? { onVote(meal) } : nil
                }
            )
        }
    }
}

extension DayColumn {
    /// Fills tomorrow's lunch with "Leftovers" when it's free (dinner leftovers become lunch).
    func planLeftoversTomorrow(after type: MealType) {
        guard let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: date) else { return }
        let slot: MealType = type == .dinner ? .lunch : type
        let day: Day
        if let existing = getPlan(tomorrow) {
            guard existing.meal(for: slot) == nil else { return }
            day = existing
        } else {
            day = Day(date: Calendar.current.startOfDay(for: tomorrow))
            modelContext.insert(day)
        }
        let meal = PlannedMeal(type: slot, day: day, title: CookingType.leftovers.rawValue, cookingType: .leftovers)
        day.plannedMeals?.append(meal)
    }
}

// MARK: - Cooked toast

private struct CookedToast: View {
    let message: String
    let onUndo: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
            Text(message)
                .font(.subheadline)
                .lineLimit(2)
            Button("Undo", action: onUndo)
                .font(.subheadline.bold())
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(.regularMaterial, in: Capsule())
        .shadow(radius: 8, y: 2)
        .padding(.horizontal)
    }
}

// MARK: - Shared Plan column (CloudKit shared zone)

struct SharedDayColumn: View {
    @Environment(SharedPlanService.self) private var sharedPlan

    let date: Date
    let sharedMeals: [SharedMealEntry]
    let isOwner: Bool
    var isPage = false
    let onOpenRecipe: (SharedMealEntry) -> Void
    let onEdit: (SharedMealEntry) -> Void
    let onVote: (SharedMealEntry) -> Void
    let onPickerTapped: (MealType, Date) -> Void

    @State private var expandedSlots: Set<MealType> = []

    @ViewBuilder
    var body: some View {
        if isPage {
            VStack(alignment: .leading, spacing: 20) {
                ForEach(MealType.allCases, id: \.self) { type in
                    VStack(alignment: .leading, spacing: 8) {
                        SlotLabel(type: type)
                        if sharedMeals.contains(where: { $0.mealType == type }) {
                            sharedSlot(for: type)
                        } else {
                            EmptySlotCard(slot: type) { onPickerTapped(type, date) }
                        }
                    }
                }
            }
        } else {
            VStack(spacing: 4) {
                DayColumnHeader(date: date)

                sharedSlot(for: .breakfast, isCollapsible: true)
                sharedSlot(for: .lunch)
                sharedSlot(for: .dinner)
                sharedSlot(for: .snack, isCollapsible: true, expandUp: true)
            }
            .padding(4)
            .background(Color(uiColor: .systemBackground).opacity(0.95))
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(Color.blue.opacity(0.2), lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 12))
        }
    }

    @ViewBuilder
    func sharedSlot(for type: MealType, isCollapsible: Bool = false, expandUp: Bool = false) -> some View {
        let meal = sharedMeals.first(where: { $0.mealType == type })
        let hasMeal = meal != nil
        let isExpanded = expandedSlots.contains(type)

        if isCollapsible && !hasMeal && !isExpanded {
            CollapsedSlotButton(type: type) {
                _ = withAnimation(.spring()) { expandedSlots.insert(type) }
            }
        } else {
            SharedMealSlotView(
                title: type.rawValue,
                meal: meal,
                expandUp: expandUp,
                isCompact: isPage,
                onTap: {
                    if let m = meal {
                        // Custom meals have no recipe to open, so tapping edits them.
                        if m.sharedRecipeData != nil { onOpenRecipe(m) } else { onEdit(m) }
                    } else {
                        onPickerTapped(type, date)
                    }
                },
                onEdit: { if let meal { onEdit(meal) } },
                onDelete: {
                    if let m = meal {
                        Task { await sharedPlan.deleteMeal(id: m.id, isOwner: isOwner) }
                        if isCollapsible {
                            withAnimation(.spring()) { expandedSlots.remove(type) }
                        }
                    }
                },
                onCloseEmpty: isCollapsible ? {
                    _ = withAnimation(.spring()) { expandedSlots.remove(type) }
                } : nil,
                onVote: meal.flatMap { m -> (() -> Void)? in
                    MealTiming.isVotable(on: date) ? { onVote(m) } : nil
                }
            )
        }
    }
}

// MARK: - Shared meal slot card

struct SharedMealSlotView: View {
    let title: String
    let meal: SharedMealEntry?
    let expandUp: Bool
    var isCompact = false

    var onTap: () -> Void
    var onEdit: () -> Void
    var onDelete: () -> Void
    var onCloseEmpty: (() -> Void)? = nil
    /// "How was it?"; nil before the meal's day.
    var onVote: (() -> Void)? = nil

    private var subtitle: String? {
        guard let meal else { return nil }
        let guests = meal.guestCount.map { $0 == 1 ? "1 person" : "\($0) people" }
        let parts = [guests, meal.notes.isEmpty ? nil : meal.notes].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    @ViewBuilder
    var body: some View {
        if isCompact, let meal {
            MealCard(
                slot: meal.mealType,
                title: meal.recipeTitle ?? meal.mealType.rawValue.capitalized,
                meta: [subtitle].compactMap { $0 },
                imageData: meal.imageData,
                sharedVotes: SharedVoteChips(votes: meal.votes),
                onTap: onTap
            ) {
                if let onVote { Button("How Was It?", systemImage: "hand.thumbsup", action: onVote) }
                Button("Edit", systemImage: "pencil", action: onEdit)
                Button("Delete", systemImage: "trash", role: .destructive, action: onDelete)
            }
        } else {
            columnBody
        }
    }

    private var columnBody: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title.uppercased())
                .font(.caption2.bold())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)

            ZStack(alignment: .topTrailing) {
                ZStack(alignment: .bottomLeading) {
                    // Background
                    if let meal {
                        if let imageData = meal.imageData, let uiImage = UIImage(data: imageData) {
                            Image(uiImage: uiImage)
                                .resizable()
                                .scaledToFill()
                                .frame(minWidth: 0, maxWidth: .infinity, minHeight: 80, maxHeight: .infinity)
                                .clipped()
                                .overlay(Color.black.opacity(0.3))
                        } else {
                            RoundedRectangle(cornerRadius: 10)
                                .fill(Color.blue.opacity(0.12))
                        }
                    } else {
                        RoundedRectangle(cornerRadius: 10)
                            .fill(Color(uiColor: .secondarySystemBackground))
                    }

                    // Text content
                    if let meal {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(meal.recipeTitle ?? meal.mealType.rawValue.capitalized)
                                .font(.caption.weight(.bold))
                                .lineLimit(2)
                                .minimumScaleFactor(0.85)
                                .foregroundStyle(meal.imageData != nil ? .white : .primary)
                            if let subtitle {
                                Text(subtitle)
                                    .font(.caption2)
                                    .foregroundStyle(meal.imageData != nil ? .white.opacity(0.8) : .secondary)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.8)
                            }
                            SharedVoteChips(votes: meal.votes, onImage: meal.imageData != nil)
                        }
                        .padding(8)
                    } else {
                        Image(systemName: "plus")
                            .font(.headline)
                            .foregroundStyle(.tertiary)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                    }
                }
                .frame(minHeight: 80, maxHeight: .infinity)
                .contentShape(Rectangle())
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .onTapGesture { onTap() }
                .contextMenu {
                    if meal != nil {
                        if let onVote { Button("How Was It?", systemImage: "hand.thumbsup", action: onVote) }
                        Button("Edit", systemImage: "pencil", action: onEdit)
                        Button("Delete", systemImage: "trash", role: .destructive, action: onDelete)
                    }
                }

                SlotCornerButton(
                    hasMeal: meal != nil,
                    expandUp: expandUp,
                    onDelete: onDelete,
                    onCloseEmpty: onCloseEmpty
                )
            }
        }
    }
}

// MARK: - Week strip (compact)

/// Seven days of the shown week with a dot per planned slot; tap a day to jump to it.
struct WeekStrip: View {
    let selected: Date
    let mealTypes: (Date) -> [MealType]
    let onSelect: (Date) -> Void

    private var days: [Date] {
        let cal = Calendar.current
        let start = cal.dateInterval(of: .weekOfYear, for: selected)?.start ?? selected
        return (0..<7).compactMap { cal.date(byAdding: .day, value: $0, to: start) }
    }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(days, id: \.self) { date in
                dayButton(date)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 8)
        .background(.bar)
    }

    private func dayButton(_ date: Date) -> some View {
        let cal = Calendar.current
        let isSelected = cal.isDate(date, inSameDayAs: selected)
        let isToday = cal.isDateInToday(date)
        let types = mealTypes(date)
        return Button { onSelect(date) } label: {
            VStack(spacing: 4) {
                Text(date.formatted("EEE"))
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
                Text(date.formatted("d"))
                    .font(.body.weight(.semibold))
                    .foregroundStyle(isSelected ? Color.white : (isToday ? Color.accentColor : Color.primary))
                    .frame(width: 36, height: 36)
                    .background {
                        if isSelected {
                            Circle().fill(isToday ? Color.accentColor : Color.primary)
                        } else if isToday {
                            Circle().strokeBorder(Color.accentColor, lineWidth: 1.5)
                        }
                    }
                HStack(spacing: 3) {
                    ForEach(types, id: \.self) { type in
                        Circle().fill(Self.color(type)).frame(width: 5, height: 5)
                    }
                }
                .frame(height: 5)
            }
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(date.formatted("EEEE d MMMM") + (isToday ? ", today" : ""))
        .accessibilityValue(types.isEmpty ? "No meals planned" : "\(types.count) meals planned")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private static func color(_ type: MealType) -> Color {
        switch type {
        case .breakfast: return .yellow
        case .lunch: return .green
        case .dinner: return .indigo
        case .snack: return .orange
        }
    }
}
