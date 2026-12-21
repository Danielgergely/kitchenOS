//
//  MealVoteSheet.swift
//  KitchenOS
//
//  "How was it?": everyone at the table taps 👍 or 👎, and the chips on meal cards.
//

import SwiftUI
import SwiftData

/// One person's 👍/👎 toggles. Tapping the selected one again clears it.
struct VoteRow<Badge: View>: View {
    let name: String
    let value: Int
    var isEditable = true
    let onSet: (Int) -> Void
    @ViewBuilder let badge: () -> Badge

    var body: some View {
        HStack(spacing: 12) {
            badge()
            Text(name)
                .font(.body)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            if isEditable {
                button(1, symbol: "hand.thumbsup", tint: .green, label: "Liked it")
                button(-1, symbol: "hand.thumbsdown", tint: .orange, label: "Didn't like it")
            } else if value != 0 {
                Image(systemName: value > 0 ? "hand.thumbsup.fill" : "hand.thumbsdown.fill")
                    .foregroundStyle(value > 0 ? .green : .orange)
                    .frame(width: 44, height: 44)
            }
        }
        .frame(minHeight: 52)
        .accessibilityElement(children: isEditable ? .contain : .ignore)
        .accessibilityLabel(VoteText.spoken(name: name, value: value))
    }

    private func button(_ target: Int, symbol: String, tint: Color, label: String) -> some View {
        let isOn = value == target
        return Button {
            HapticManager.impact(style: isOn ? .light : .medium)
            onSet(isOn ? 0 : target)
        } label: {
            Image(systemName: isOn ? symbol + ".fill" : symbol)
                .font(.title3)
                .foregroundStyle(isOn ? Color.white : tint)
                .frame(width: 48, height: 44)
                .background(Capsule().fill(isOn ? tint : tint.opacity(0.12)))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(name): \(label)")
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

enum VoteText {
    /// "Mia liked it" / "Mia didn't like it" / "Mia hasn't voted"
    static func spoken(name: String, value: Int) -> String {
        switch value {
        case 1: "\(name) liked it"
        case -1: "\(name) didn't like it"
        default: "\(name) hasn't voted"
        }
    }

    static func summary(likes: [String], dislikes: [String]) -> String {
        var parts: [String] = []
        if !likes.isEmpty { parts.append("\(ListFormatter.localizedString(byJoining: likes)) liked it") }
        if !dislikes.isEmpty { parts.append("\(ListFormatter.localizedString(byJoining: dislikes)) didn't") }
        return parts.joined(separator: ", ")
    }
}

struct MealVoteSheet: View {
    let meal: PlannedMeal

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query private var allMembers: [HouseholdMember]

    private var members: [HouseholdMember] { HouseholdStore.roster(allMembers) }

    private var isGone: Bool { meal.modelContext == nil || meal.isDeleted }

    var body: some View {
        if isGone {
            Color.clear.onAppear { dismiss() }
        } else {
            content
        }
    }

    private var content: some View {
        let votes = HouseholdStore.resolvedVotes(meal)
        return NavigationStack {
            List {
                Section {
                    ForEach(members) { member in
                        VoteRow(name: member.name, value: votes[member.id] ?? 0) { value in
                            withAnimation(.snappy) {
                                HouseholdStore.setVote(value, member: member.id, on: meal, in: modelContext)
                            }
                        } badge: {
                            MemberBadge(member: member)
                        }
                    }
                } header: {
                    Text(subtitle)
                } footer: {
                    if members.count < 2 {
                        Text("Add people in Settings → Household.")
                    }
                }
            }
            .navigationTitle(meal.displayTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .onAppear { HouseholdStore.ensureMe(in: modelContext) }
        }
        .presentationDetents([.medium, .large])
    }

    private var subtitle: String {
        let date = meal.day?.date.formatted(.dateTime.weekday(.wide).day().month(.wide)) ?? ""
        return "\(meal.type.rawValue) · \(date)"
    }
}

/// 👍/👎 counts on a meal card; on wide cards also the likers' badges.
struct VoteChips: View {
    let likes: [HouseholdMember]
    let dislikes: [HouseholdMember]
    var showsFaces = false
    /// White text over a photo.
    var onImage = false

    var body: some View {
        if !likes.isEmpty || !dislikes.isEmpty {
            HStack(spacing: 6) {
                if !likes.isEmpty { chip(likes, symbol: "hand.thumbsup.fill", tint: .green) }
                if !dislikes.isEmpty { chip(dislikes, symbol: "hand.thumbsdown.fill", tint: .orange) }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(VoteText.summary(likes: likes.map(\.name), dislikes: dislikes.map(\.name)))
        }
    }

    private func chip(_ members: [HouseholdMember], symbol: String, tint: Color) -> some View {
        HStack(spacing: 3) {
            Image(systemName: symbol)
            if showsFaces, members.count <= 3 {
                HStack(spacing: -4) {
                    ForEach(members) { MemberBadge(member: $0, size: 16) }
                }
            } else {
                Text("\(members.count)").monospacedDigit()
            }
        }
        .font(.caption2.weight(.semibold))
        .foregroundStyle(onImage ? Color.white : tint)
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(Capsule().fill(onImage ? Color.black.opacity(0.35) : tint.opacity(0.14)))
    }
}

extension VoteChips {
    init(meal: PlannedMeal, members: [HouseholdMember], showsFaces: Bool = false, onImage: Bool = false) {
        let votes = HouseholdStore.resolvedVotes(meal)
        let roster = HouseholdStore.roster(members)
        self.init(likes: roster.filter { votes[$0.id] == 1 }, dislikes: roster.filter { votes[$0.id] == -1 },
                  showsFaces: showsFaces, onImage: onImage)
    }
}

/// Day page row under a meal whose time has passed and nobody has rated yet.
struct HowWasItRow: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Text("How was it?")
                    .font(.subheadline.weight(.medium))
                Spacer()
                Image(systemName: "hand.thumbsup").foregroundStyle(.green)
                Image(systemName: "hand.thumbsdown").foregroundStyle(.orange)
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 44)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(uiColor: .secondarySystemGroupedBackground)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("How was it? Rate this meal")
    }
}

// MARK: - Shared plan

/// Votes on a shared-plan meal: this person votes, everyone else's votes are shown.
struct SharedMealVoteSheet: View {
    let entryID: String
    let isOwner: Bool

    @Environment(SharedPlanService.self) private var sharedPlan
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query private var allMembers: [HouseholdMember]
    @State private var nameDraft = ""

    private var entry: SharedMealEntry? { sharedPlan.meals.first { $0.id == entryID } }
    private var me: HouseholdMember? { HouseholdStore.roster(allMembers).first(where: \.isMe) }
    private var hasName: Bool {
        let name = me?.name.trimmingCharacters(in: .whitespaces) ?? ""
        return !name.isEmpty && name != "Me"
    }

    var body: some View {
        let votes = entry?.votes ?? [:]
        let mine = sharedPlan.voterKey.flatMap { votes[$0]?.value } ?? 0
        let others = SharedVotes.active(votes).filter { $0.key != sharedPlan.voterKey }
        NavigationStack {
            List {
                Section {
                    if !hasName {
                        TextField("Your name", text: $nameDraft)
                            .textContentType(.givenName)
                    }
                    VoteRow(name: hasName ? (me?.name ?? "Me") : "You", value: mine) { value in
                        let draft = nameDraft.trimmingCharacters(in: .whitespaces)
                        if !hasName, !draft.isEmpty { me?.name = draft }
                        let name = hasName || !draft.isEmpty ? (me?.name ?? draft) : "Someone"
                        Task { await sharedPlan.vote(value, on: entryID, name: name, isOwner: isOwner) }
                    } badge: {
                        if let me { MemberBadge(member: me) }
                    }
                } header: {
                    Text(subtitle)
                } footer: {
                    if !hasName { Text("Others in the plan see this name.") }
                }
                if !others.isEmpty {
                    Section("Others") {
                        ForEach(others, id: \.key) { other in
                            VoteRow(name: other.vote.name, value: other.vote.value, isEditable: false, onSet: { _ in }) {
                                Circle().fill(Color.secondary.opacity(0.2)).frame(width: 32, height: 32)
                                    .overlay(Text(other.vote.name.prefix(1).uppercased()).font(.subheadline.weight(.semibold)))
                            }
                        }
                    }
                }
            }
            .navigationTitle(entry?.recipeTitle ?? "How Was It?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .task { await sharedPlan.loadVoterKey() }
            .onAppear { HouseholdStore.ensureMe(in: modelContext) }
        }
        .presentationDetents([.medium, .large])
    }

    private var subtitle: String {
        guard let entry else { return "" }
        return "\(entry.mealType.rawValue) · \(entry.date.formatted(.dateTime.weekday(.wide).day().month(.wide)))"
    }
}

/// 👍/👎 counts for a shared meal.
struct SharedVoteChips: View {
    let votes: [String: SharedVote]?
    var onImage = false

    var body: some View {
        let active = SharedVotes.active(votes)
        let likes = active.filter { $0.vote.value > 0 }.map(\.vote.name)
        let dislikes = active.filter { $0.vote.value < 0 }.map(\.vote.name)
        if !active.isEmpty {
            HStack(spacing: 6) {
                if !likes.isEmpty { chip(likes.count, symbol: "hand.thumbsup.fill", tint: .green) }
                if !dislikes.isEmpty { chip(dislikes.count, symbol: "hand.thumbsdown.fill", tint: .orange) }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(VoteText.summary(likes: likes, dislikes: dislikes))
        }
    }

    private func chip(_ count: Int, symbol: String, tint: Color) -> some View {
        HStack(spacing: 3) {
            Image(systemName: symbol)
            Text("\(count)").monospacedDigit()
        }
        .font(.caption2.weight(.semibold))
        .foregroundStyle(onImage ? Color.white : tint)
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(Capsule().fill(onImage ? Color.black.opacity(0.35) : tint.opacity(0.14)))
    }
}
