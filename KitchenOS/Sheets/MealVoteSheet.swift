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

    var body: some View {
        let votes = HouseholdStore.resolvedVotes(meal)
        NavigationStack {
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
