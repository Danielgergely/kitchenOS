//
//  TodayView.swift
//  KitchenOS
//
//  Created by Daniel Gergely on 3/3/26.
//
import SwiftUI
import SwiftData

struct TodayView: View {
    let onOpen: (AppTab) -> Void
    let onSettings: () -> Void

    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @Query private var days: [Day]
    @Query private var members: [HouseholdMember]

    @State private var desk = PlanDesk()
    @State private var isWide = false
    #if DEBUG
    @State private var isEditing = SampleData.screen == "editTiles"
    #else
    @State private var isEditing = false
    #endif
    @State private var date = Calendar.current.startOfDay(for: Date())
    @AppStorage(PlanSource.storageKey) private var planSource: PlanSource = .mine

    private var showsShared: Bool { planSource == .shared && CloudKitSharingCoordinator.shared.isInSharedPlan }

    var body: some View {
        NavigationStack {
            ScrollView {
                Group {
                    if isWide {
                        VStack(alignment: .leading, spacing: 16) {
                            HStack(alignment: .top, spacing: 16) {
                                DayMeals(date: date, desk: desk, isShared: showsShared).frame(maxWidth: .infinity)
                                side.frame(maxWidth: .infinity)
                            }
                            if let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: date) {
                                SectionTitle(text: "Tomorrow").padding(.leading, 4)
                                DayMeals(date: tomorrow, desk: desk, isShared: showsShared, isWide: true)
                            }
                        }
                    } else {
                        VStack(spacing: 14) {
                            DayMeals(date: date, desk: desk, isShared: showsShared)
                            side
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 4)
                .padding(.bottom, 24)
                .frame(maxWidth: 1180)
                .frame(maxWidth: .infinity)
            }
            .themedGround()
            .navigationTitle(date.formatted(.dateTime.weekday(.wide)))
            .navigationSubtitle(date.formatted(.dateTime.day().month(.wide)))
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(action: onSettings) { settingsBadge }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Settings")
                }
                .sharedBackgroundVisibility(.hidden)
            }
        }
        .onGeometryChange(for: Bool.self) { $0.size.width >= 700 } action: { isWide = $0 }
        .planDesk(desk)
        // The app can stay open past midnight.
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { date = Calendar.current.startOfDay(for: Date()) }
        }
    }

    private var side: some View {
        VStack(spacing: 14) {
            if !showsShared {
                FairnessHintView { recipe, slot in
                    withAnimation(.spring()) {
                        MealSlotEditor.assign(recipe: recipe, snapshot: DataExchangeService.planSnapshot(recipe), type: slot.type,
                                              date: slot.date, days: days, in: modelContext)
                    }
                }
            }
            TodayTiles(isEditing: isEditing, onOpen: onOpen) { desk.recipe = $0 }
            Button(isEditing ? "Done" : "Edit Tiles") { withAnimation(.snappy) { isEditing.toggle() } }
                .font(.block(.subheadline, .bold))
                .foregroundStyle(Theme.muted)
                .frame(minHeight: 44)
        }
    }

    /// The person's initial once they have a name in the household.
    private var settingsBadge: some View {
        let me = HouseholdStore.roster(members).first(where: \.isMe)
        let name = me?.name.trimmingCharacters(in: .whitespaces) ?? ""
        return Group {
            if let me, !me.emoji.isEmpty {
                Text(me.emoji)
            } else if name.isEmpty || name == "Me" {
                Image(systemName: "person.fill").font(.subheadline.weight(.bold))
            } else {
                Text(name.prefix(1).uppercased()).font(.block(.headline, .heavy))
            }
        }
        .foregroundStyle(Theme.ground)
        .frame(width: 40, height: 40)
        .background(Theme.ink, in: Circle())
        .frame(width: 44, height: 44)
        .contentShape(Circle())
    }
}
