//
//  WeekPlanView.swift
//  KitchenOS
//
//  Created by Daniel Gergely on 2/16/26.
//
import SwiftUI
import SwiftData
import CloudKit

struct WeekPlanView: View {
    /// Phone and folded Duo: rows, a day opens its page. Unfolded Duo: rows beside the day. iPad: columns above the day.
    private nonisolated enum Layout: Equatable {
        case list, split, columns

        init(_ size: CGSize) {
            if size.width < 700 { self = .list }
            else if size.height < 760 { self = .split }
            else { self = .columns }
        }
    }

    @Environment(\.modelContext) private var modelContext
    @Environment(SharedPlanService.self) private var sharedPlan
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Query private var days: [Day]
    @Query private var allRecipes: [Recipe]

    private let coordinator = CloudKitSharingCoordinator.shared

    @State private var desk = PlanDesk()
    @State private var layout: Layout = .list
    @State private var weekOffset = 0
    @State private var selectedDay = Calendar.current.startOfDay(for: Date())
    @State private var openDay: Date?
    @State private var showSharingSheet = false
    @AppStorage(PlanSource.storageKey) private var planSource: PlanSource = .mine

    private var isInSharedPlan: Bool { coordinator.isInSharedPlan }
    private var showsShared: Bool { planSource == .shared && isInSharedPlan }
    private var today: Date { Calendar.current.startOfDay(for: Date()) }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                header
                if isInSharedPlan { sourcePicker }
                sharedBanners
                content
            }
            .themedGround()
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(item: $openDay) { date in
                dayPage(date)
            }
        }
        .onGeometryChange(for: Layout.self) { Layout($0.size) } action: { layoutChanged(to: $0) }
        .planDesk(desk)
        .sheet(isPresented: $showSharingSheet) {
            SharingSheet(coordinator: coordinator)
        }
        .onChange(of: planSource) { _, source in
            if source == .shared { Task { await refreshSharedPlan() } }
        }
        .onChange(of: isInSharedPlan) { _, inPlan in
            if !inPlan { planSource = .mine }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active && showsShared { Task { await refreshSharedPlan() } }
        }
        .alert("Shared Plan", isPresented: Binding(
            get: { sharedPlan.lostAccessMessage != nil },
            set: { if !$0 { sharedPlan.dismissLostAccessMessage() } }
        )) {
            Button("OK", role: .cancel) { sharedPlan.dismissLostAccessMessage() }
        } message: {
            Text(sharedPlan.lostAccessMessage ?? "")
        }
        .onAppear {
            #if DEBUG
            if SampleData.screen == "vote", let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: today) {
                desk.vote = plan(for: yesterday)?.meal(for: .dinner)
            }
            if SampleData.screen == "pastDay" { openDay = Calendar.current.date(byAdding: .day, value: -2, to: today) }
            if SampleData.screen == "day" { openDay = today }
            #endif
            Task {
                await coordinator.refreshExistingShare()
                // A shared view was remembered but the share is gone: fall back.
                if planSource == .shared && !isInSharedPlan {
                    planSource = .mine
                } else if showsShared {
                    await refreshSharedPlan()
                }
            }
        }
    }

    // MARK: Header

    private var weekTitle: String {
        switch weekOffset {
        case 0: "This week"
        case 1: "Next week"
        case -1: "Last week"
        default: weekRange
        }
    }

    private var weekRange: String {
        let dates = dates(for: weekOffset)
        guard let first = dates.first, let last = dates.last else { return "" }
        return (first..<last).formatted(.interval.day().month(.abbreviated))
    }

    private var header: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 0) {
                Text(weekTitle).font(.block(.largeTitle, .black)).foregroundStyle(Theme.ink)
                    .lineLimit(1).minimumScaleFactor(0.6)
                    .accessibilityAddTraits(.isHeader)
                if abs(weekOffset) <= 1 {
                    Text(weekRange).font(.block(.subheadline, .bold)).foregroundStyle(Theme.muted)
                }
            }
            Spacer(minLength: 0)
            if weekOffset != 0 {
                Button("Today") { show(week: 0) }
                    .font(.block(.subheadline))
                    .foregroundStyle(Theme.ink)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 44)
                    .background(Theme.card, in: Capsule())
                    .buttonStyle(.pressable)
                    .accessibilityLabel("Back to this week")
            }
            roundButton("chevron.left", label: "Previous week") { show(week: weekOffset - 1) }
            roundButton("chevron.right", label: "Next week") { show(week: weekOffset + 1) }
            roundButton(isInSharedPlan ? "person.2.fill" : "person.2", label: "Share plan") { showSharingSheet = true }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 10)
    }

    private func roundButton(_ icon: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.subheadline.weight(.heavy)).foregroundStyle(Theme.ink)
                .frame(width: 44, height: 44)
                .background(Theme.card, in: Circle())
        }
        .buttonStyle(.pressable)
        .accessibilityLabel(label)
    }

    private var sourcePicker: some View {
        ChipPicker(options: [(PlanSource.mine, "My Plan"), (.shared, "Shared")], selection: $planSource)
            .padding(.bottom, 10)
    }

    /// The spinner only shows on a true cold load; with meals on screen the refresh is silent.
    @ViewBuilder
    private var sharedBanners: some View {
        if showsShared {
            if sharedPlan.isLoading && sharedPlan.meals.isEmpty {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("Loading shared plan…").font(.subheadline).foregroundStyle(Theme.muted)
                }
                .padding(.bottom, 8)
            } else if let error = sharedPlan.error {
                HStack(spacing: 8) {
                    Text(error).font(.subheadline).lineLimit(2)
                    Spacer()
                    Button("Retry") { Task { await refreshSharedPlan() } }.font(.block(.subheadline)).frame(minHeight: 44)
                }
                .foregroundStyle(Theme.onBright)
                .padding(.horizontal, 16)
                .background(Theme.orange, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
            }
        }
    }

    // MARK: Content

    @ViewBuilder
    private var content: some View {
        switch layout {
        case .list:
            weekPager { offset in
                ScrollView {
                    VStack(spacing: 14) {
                        matrix(offset, style: .rows, selected: nil)
                        hints(offset)
                    }
                    .padding(.horizontal, 12)
                    .padding(.bottom, 110)
                }
            }
        case .split:
            HStack(spacing: 0) {
                weekPager { offset in
                    ScrollView {
                        matrix(offset, style: .rows, selected: selectedDay)
                            .padding(.horizontal, 12)
                            .padding(.bottom, 110)
                    }
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        dayTitle(selectedDay)
                        DayMeals(date: selectedDay, desk: desk, isShared: showsShared).id(selectedDay)
                        hints(weekOffset)
                    }
                    .padding(.horizontal, 12)
                    .padding(.bottom, 24)
                }
                .frame(maxWidth: .infinity)
            }
        case .columns:
            weekPager { offset in
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        matrix(offset, style: .columns, selected: selectedDay)
                        dayTitle(selectedDay)
                        DayMeals(date: selectedDay, desk: desk, isShared: showsShared, isWide: true).id(selectedDay)
                        hints(offset)
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 60)
                }
            }
        }
    }

    private func weekPager(@ViewBuilder page: @escaping (Int) -> some View) -> some View {
        // Not a page-style TabView: that one cuts its content off above the tab bar.
        ScrollView(.horizontal) {
            LazyHStack(spacing: 0) {
                ForEach(-26...26, id: \.self) { offset in
                    page(offset).containerRelativeFrame(.horizontal)
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.paging)
        .scrollIndicators(.hidden)
        .scrollPosition(id: Binding(get: { weekOffset }, set: { if let week = $0 { show(week: week) } }))
        .clipped()
        .ignoresSafeArea(.container, edges: .bottom)
    }

    private func dayTitle(_ date: Date) -> some View {
        SectionTitle(text: date.formatted(.dateTime.weekday(.wide).day().month(.wide)))
            .padding(.horizontal, 4)
    }

    private func matrix(_ offset: Int, style: WeekMatrix.Style, selected: Date?) -> some View {
        WeekMatrix(dates: dates(for: offset), style: style, selected: selected, cell: cell) { date in
            if layout == .list { openDay = date } else {
                withAnimation(reduceMotion ? nil : .snappy) { selectedDay = date }
            }
        } onTapCell: { date, type in
            tap(date, type)
        }
    }

    /// Fairness hint and leftovers look 7 days ahead, so past weeks don't show them.
    @ViewBuilder
    private func hints(_ offset: Int) -> some View {
        if !showsShared, offset >= 0, let first = dates(for: offset).first {
            if offset == 0 { FairnessHintView(onPlan: planHint) }
            LeftoversPanel(start: max(first, today), onPlan: planHint)
        }
    }

    private func planHint(_ recipe: Recipe, _ slot: LeftoverSuggester.Slot) {
        withAnimation(.spring()) {
            MealSlotEditor.assign(recipe: recipe, snapshot: DataExchangeService.planSnapshot(recipe), type: slot.type,
                                  date: slot.date, days: days, in: modelContext)
        }
    }

    private func dayPage(_ date: Date) -> some View {
        ScrollView {
            DayMeals(date: date, desk: desk, isShared: showsShared)
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
        }
        .themedGround()
        .navigationTitle(date.formatted(.dateTime.weekday(.wide)))
        .navigationSubtitle(date.formatted(.dateTime.day().month(.wide)))
        .navigationBarTitleDisplayMode(.large)
    }

    // MARK: Cells

    private func cell(_ date: Date, _ type: MealType) -> WeekCell? {
        if showsShared {
            return sharedMeal(date, type).map { WeekCell(title: $0.recipeTitle ?? type.rawValue, imageData: $0.imageData) }
        }
        guard let meal = plan(for: date)?.meal(for: type) else { return nil }
        let cooking = meal.cookingType ?? .homeCooked
        return WeekCell(title: meal.displayTitle,
                        imageData: meal.recipe?.image ?? PlanLookup.leftoverImage(for: meal, on: date, days: days),
                        symbol: cooking == .homeCooked ? .food(meal.recipe?.type ?? .mainDish) : .system(cooking.icon),
                        isCooked: meal.cookedAt != nil, isLeftover: cooking == .leftovers)
    }

    private func sharedMeal(_ date: Date, _ type: MealType) -> SharedMealEntry? {
        sharedPlan.meals.first { $0.mealType == type && Calendar.current.isDate($0.date, inSameDayAs: date) }
    }

    private func tap(_ date: Date, _ type: MealType) {
        if layout != .list { selectedDay = date }
        if showsShared {
            if let entry = sharedMeal(date, type) {
                SharedRecipeOpener.open(entry, desk: desk, library: allRecipes)
            } else {
                desk.slot = .init(type: type, date: date, isShared: true)
            }
        } else if let meal = plan(for: date)?.meal(for: type) {
            if let recipe = meal.recipe { desk.recipe = recipe } else if layout == .list { openDay = date }
        } else {
            desk.slot = .init(type: type, date: date, isShared: false)
        }
    }

    // MARK: Dates

    private func plan(for date: Date) -> Day? { RecordDeduplicator.canonicalDay(in: days, for: date) }

    private func dates(for offset: Int) -> [Date] {
        let cal = Calendar.current
        let shifted = cal.date(byAdding: .weekOfYear, value: offset, to: today) ?? today
        let start = cal.dateInterval(of: .weekOfYear, for: shifted)?.start ?? shifted
        return (0..<7).compactMap { cal.date(byAdding: .day, value: $0, to: start) }
    }

    private func show(week: Int) {
        guard week != weekOffset, (-26...26).contains(week) else { return }
        withAnimation(reduceMotion ? nil : .spring(duration: 0.35, bounce: 0)) { weekOffset = week }
        selectedDay = week == 0 ? today : (dates(for: week).first ?? today)
    }

    /// Unfolding with a day open keeps that day, now beside the week.
    private func layoutChanged(to new: Layout) {
        layout = new
        if new != .list, let day = openDay {
            selectedDay = day
            openDay = nil
        }
    }

    private func refreshSharedPlan() async {
        await sharedPlan.refresh(isOwner: coordinator.ownsSharedPlan)
    }
}
