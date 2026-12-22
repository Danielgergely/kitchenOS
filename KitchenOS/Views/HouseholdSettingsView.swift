//
//  HouseholdSettingsView.swift
//  KitchenOS
//
//  Settings → Household: the people who vote on meals.
//

import SwiftUI
import SwiftData

extension MemberColor {
    var color: Color {
        switch self {
        case .blue: Theme.blue
        case .green: Theme.green
        case .orange: Theme.orange
        case .pink: Theme.pink
        case .purple: Theme.aubergine
        case .teal: Color(hex: 0x7FD1C7)
        case .red: Color(hex: 0xF08A8A)
        case .yellow: Theme.yellow
        }
    }

    var title: String { rawValue.capitalized }
}

/// Round badge: emoji, else the initial on the member's colour.
struct MemberBadge: View {
    let member: HouseholdMember
    var size: CGFloat = 32

    var body: some View {
        ZStack {
            Circle().fill(member.color.color.opacity(member.emoji.isEmpty ? 1 : 0.55))
            Text(member.badge)
                .font(.system(size: size * (member.emoji.isEmpty ? 0.45 : 0.55), weight: .heavy, design: .rounded))
                .foregroundStyle(member.color == .purple ? Color.white : Theme.onBright)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

struct HouseholdSettingsView: View {
    @Environment(\.modelContext) private var modelContext
    @Query private var allMembers: [HouseholdMember]
    @State private var editing: HouseholdMember?
    @State private var isAdding = false

    private var members: [HouseholdMember] { HouseholdStore.roster(allMembers) }

    var body: some View {
        ThemedList {
            Section {
                ForEach(members) { member in
                    Button { editing = member } label: {
                        HStack(spacing: 12) {
                            MemberBadge(member: member)
                            Text(member.name.isEmpty ? "Unnamed" : member.name)
                                .foregroundStyle(.primary)
                            if member.isMe {
                                Text("This device").font(.subheadline).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .deleteDisabled(member.isMe)
                }
                .onDelete { offsets in
                    for index in offsets { HouseholdStore.delete(members[index], in: modelContext) }
                }
                .onMove(perform: move)

                Button {
                    isAdding = true
                } label: {
                    Label("Add Person", systemImage: "plus")
                }
            } footer: {
                Text("Everyone here can rate meals with 👍 or 👎. Suggestions favour dishes the whole household likes.")
            }
        }
        .navigationTitle("Household")
        .toolbar { EditButton() }
        .onAppear {
            HouseholdStore.ensureMe(in: modelContext)
            #if DEBUG
            if SampleData.screen == "memberEditor" { editing = members.first { $0.name == "Mia" } }
            #endif
        }
        .sheet(item: $editing) { member in
            MemberEditorSheet(member: member)
        }
        .sheet(isPresented: $isAdding) {
            MemberEditorSheet(member: nil, nextSortOrder: (members.map(\.sortOrder).max() ?? 0) + 1)
        }
    }

    private func move(from source: IndexSet, to destination: Int) {
        var ordered = members
        ordered.move(fromOffsets: source, toOffset: destination)
        for (index, member) in ordered.enumerated() { member.sortOrder = index }
    }
}

struct MemberEditorSheet: View {
    let member: HouseholdMember?
    var nextSortOrder = 1

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var emoji = ""
    @State private var color: MemberColor = .blue

    var body: some View {
        NavigationStack {
            ThemedForm {
                Section {
                    TextField("Name", text: $name)
                        .textContentType(.givenName)
                    TextField("Emoji (optional)", text: Binding(
                        get: { emoji },
                        set: { emoji = String($0.trimmingCharacters(in: .whitespaces).suffix(1)) }
                    ))
                }
                Section("Colour") {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 44)), count: 4), spacing: 12) {
                        ForEach(MemberColor.allCases) { option in
                            Button {
                                color = option
                            } label: {
                                Circle()
                                    .fill(option.color)
                                    .frame(width: 36, height: 36)
                                    .overlay {
                                        if option == color {
                                            Image(systemName: "checkmark").font(.footnote.bold()).foregroundStyle(.white)
                                        }
                                    }
                                    .frame(width: 44, height: 44)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(option.title)
                            .accessibilityAddTraits(option == color ? .isSelected : [])
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
            .navigationTitle(member == nil ? "Add Person" : "Edit Person")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                        .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onAppear {
                guard let member else { return }
                name = member.name
                emoji = member.emoji
                color = member.color
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func save() {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if let member {
            member.name = trimmed
            member.emoji = emoji
            member.colorName = color.rawValue
        } else {
            modelContext.insert(HouseholdMember(name: trimmed, emoji: emoji, color: color, sortOrder: nextSortOrder))
        }
        HapticManager.notification(type: .success)
        dismiss()
    }
}
