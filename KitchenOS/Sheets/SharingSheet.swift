//
//  SharingSheet.swift
//  KitchenOS
//
//  Created by Daniel Gergely on 5/19/26.
//

import SwiftUI
import CloudKit

/// Shown when the user taps the sharing icon in the week plan toolbar.
/// Displays sharing state and management options for both owners and participants.
struct SharingSheet: View {
    let coordinator: CloudKitSharingCoordinator
    @Environment(SharedPlanService.self) private var sharedPlan
    @Environment(\.dismiss) private var dismiss

    @State private var showSharePlanSheet = false
    @State private var showManageAccessSheet = false
    @State private var showStopSharingAlert = false
    @State private var showInviteOnlyAlert = false

    var body: some View {
        NavigationStack {
            ThemedForm {
                if let share = coordinator.currentShare {
                    ownerSection(share: share)
                } else if sharedPlan.hasAcceptedShare {
                    participantSection
                } else {
                    notSharingSection
                }

                if let msg = coordinator.errorMessage ?? sharedPlan.error {
                    Section {
                        Text(msg).font(.caption).foregroundStyle(Theme.warning)
                    }
                }
            }
            .navigationTitle("Meal Plan Sharing")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .sheet(isPresented: $showSharePlanSheet) {
                SharePlanSheet(coordinator: coordinator) {
                    Task { await coordinator.refreshShare() }
                }
            }
            .sheet(isPresented: $showManageAccessSheet) {
                if let share = coordinator.currentShare, let container = CloudKitAvailability.container {
                    CloudSharingView(
                        mode: .manage(share: share, container: container),
                        onDone: { Task { await coordinator.refreshShare() } },
                        onError: { message in
                            Task { await coordinator.refreshShare(reportingError: message) }
                        }
                    )
                    .ignoresSafeArea()
                }
            }
            .alert("Stop Sharing?", isPresented: $showStopSharingAlert) {
                Button("Stop Sharing", role: .destructive) {
                    Task {
                        await coordinator.stopSharing()
                        if coordinator.currentShare == nil { dismiss() }
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This will remove access for everyone you've shared with. Their copy of the plan will no longer update.")
            }
            .alert("Make Invite-Only?", isPresented: $showInviteOnlyAlert) {
                Button("Make Invite-Only", role: .destructive) {
                    Task { await coordinator.makeInviteOnly() }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("People who joined through the old link lose access and need a new invite.")
            }
        }
        .onAppear {
            Task { await coordinator.refreshExistingShare() }
        }
    }

    // MARK: - Owner view

    @ViewBuilder
    private func ownerSection(share: CKShare) -> some View {
        let guests = share.participants.filter { $0.role != .owner }
        let canRemove = share.publicPermission == .none

        Section {
            if guests.isEmpty {
                Label("No one has joined yet", systemImage: "person.badge.clock")
                    .foregroundStyle(.secondary)
                    .font(.subheadline)
            } else {
                ForEach(guests, id: \.participantID) { p in
                    participantRow(p)
                        .swipeActions {
                            if canRemove {
                                Button(CloudKitSharingCoordinator.isUnusedInviteLink(p) ? "Revoke" : "Remove",
                                       role: .destructive) {
                                    Task { await coordinator.remove(participant: p) }
                                }
                            }
                        }
                }
            }
        } header: {
            Text("Shared with")
        } footer: {
            if canRemove && !guests.isEmpty {
                Text("Swipe left on a person to remove them.")
            }
        }

        if !canRemove {
            Section {
                Button {
                    showInviteOnlyAlert = true
                } label: {
                    Label("Make Invite-Only", systemImage: "lock")
                }
            } footer: {
                Text("Anyone with your plan's link can join it.")
            }
        }

        Section(header: Text("Actions")) {
            Button {
                showSharePlanSheet = true
            } label: {
                Label("Invite Someone", systemImage: "square.and.arrow.up")
            }
            // Hidden for link shares: the system UI could convert them and drop
            // link joiners without the warning shown by Make Invite-Only.
            if !coordinator.isLinkPublic {
                Button {
                    showManageAccessSheet = true
                } label: {
                    Label("Manage Access", systemImage: "person.2.badge.gearshape")
                }
            }
            Button(role: .destructive) {
                showStopSharingAlert = true
            } label: {
                Label("Stop Sharing", systemImage: "xmark.circle")
            }
        }
    }

    private func participantRow(_ p: CKShare.Participant) -> some View {
        let isLink = CloudKitSharingCoordinator.isUnusedInviteLink(p)
        let name = p.userIdentity.nameComponents
            .map { PersonNameComponentsFormatter.localizedString(from: $0, style: .default) }
            .flatMap { $0.isEmpty ? nil : $0 }
        let status: String = {
            if isLink { return "Not used yet" }
            if p.acceptanceStatus == .pending { return "Invited" }
            return p.permission == .readWrite ? "Can Edit" : "View Only"
        }()
        return HStack {
            Image(systemName: isLink ? "link" : "person.fill").foregroundStyle(Theme.ink)
            Text(isLink ? "Invite link" : (name ?? "Guest"))
            Spacer()
            Text(status).font(.caption).foregroundStyle(.secondary)
        }
    }

    // MARK: - Participant view

    private var participantSection: some View {
        Group {
            Section(header: Text("Joined plan")) {
                HStack {
                    Image(systemName: "person.fill").foregroundStyle(Theme.ink)
                    Text(sharedPlan.ownerDisplayName ?? "Partner's plan")
                    Spacer()
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.ink)
                }
            }

            Section {
                Button(role: .destructive) {
                    Task {
                        if await sharedPlan.leave() { dismiss() }
                    }
                } label: {
                    Label("Leave Shared Plan", systemImage: "rectangle.portrait.and.arrow.right")
                }
            } footer: {
                Text("You'll lose access to the shared plan but keep your own meals.")
            }
        }
    }

    // MARK: - Not sharing view

    private var notSharingSection: some View {
        Section(
            footer: Text("Invite a partner or family member to view and edit this meal plan together.")
        ) {
            if coordinator.isLoading {
                HStack {
                    ProgressView().scaleEffect(0.8)
                    Text("Setting up…").foregroundStyle(.secondary)
                }
            } else {
                Button {
                    showSharePlanSheet = true
                } label: {
                    Label("Share Your Plan", systemImage: "square.and.arrow.up")
                }
            }
        }
    }
}
