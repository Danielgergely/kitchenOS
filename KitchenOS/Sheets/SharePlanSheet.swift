//
//  SharePlanSheet.swift
//  KitchenOS
//
//  Created by Daniel Gergely on 5/19/26.
//

import SwiftUI
import CloudKit

// Invite sheet. The share is invite-only, so each link is a one-time URL that lets
// exactly one person join; ShareLink then sends it through any app (Messages, Mail,
// WhatsApp…). UICloudSharingController(preparationHandler:) is avoided because it
// shows a blank UI when the CloudKit zone isn't ready yet.
struct SharePlanSheet: View {
    let coordinator: CloudKitSharingCoordinator
    var onDismiss: (() -> Void)? = nil

    @State private var phase: Phase = .creating
    @Environment(\.dismiss) private var dismiss

    enum Phase {
        case creating
        case ready(URL)
        case copied(URL)
        case error(String)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Spacer()
                content
                Spacer()
            }
            .padding(24)
            .frame(maxWidth: .infinity)
            .themedGround()
            .navigationTitle("Share Meal Plan")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") {
                        dismiss()
                        onDismiss?()
                    }
                }
            }
        }
        .task { await createShare() }
    }

    // MARK: - Phase views

    @ViewBuilder
    private var content: some View {
        switch phase {
        case .creating:
            creatingView

        case .ready(let url), .copied(let url):
            readyView(url: url)

        case .error(let message):
            errorView(message: message)
        }
    }

    private var creatingView: some View {
        VStack(spacing: 20) {
            ProgressView()
                .scaleEffect(1.5)
            Text("Creating invite link…")
                .foregroundStyle(.secondary)
        }
    }

    private func readyView(url: URL) -> some View {
        VStack(spacing: 28) {
            Image(systemName: "person.2.fill")
                .font(.system(size: 52, weight: .bold))
                .foregroundStyle(Theme.onBright)
                .frame(width: 150, height: 150)
                .background(Theme.green, in: Circle())

            VStack(spacing: 8) {
                Text("Invite someone to your plan")
                    .font(.block(.title, .black))
                Text(coordinator.isLinkPublic
                     ? "Anyone with this link can join and edit your meal plan."
                     : "This link lets one person join and edit your meal plan.")
                    .font(.body)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
            }

            // Link preview
            HStack {
                Image(systemName: "link")
                    .foregroundStyle(.secondary)
                Text(url.absoluteString)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .padding(12)
            .background(Theme.card, in: Capsule())

            VStack(spacing: 12) {
                // ShareLink: opens the native iOS share sheet (Messages, AirDrop, Mail, etc.)
                ShareLink(
                    item: url,
                    subject: Text("Join My Meal Plan"),
                    message: Text("I'm using MealOS to plan our meals. Tap the link to join my household plan.")
                ) {
                    Label("Send Invite Link", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.block)

                Button {
                    UIPasteboard.general.url = url
                    withAnimation { phase = .copied(url) }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                        withAnimation { phase = .ready(url) }
                    }
                } label: {
                    Label(
                        isCopied ? "Copied!" : "Copy Link",
                        systemImage: isCopied ? "checkmark" : "link"
                    )
                }
                .buttonStyle(BlockButtonStyle(fill: Theme.card, ink: Theme.ink, height: 50))

                if !coordinator.isLinkPublic {
                    Button("New Link for Someone Else") {
                        Task { await createShare(fresh: true) }
                    }
                    .font(.subheadline)
                }
            }
        }
    }

    private func errorView(message: String) -> some View {
        VStack(spacing: 20) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 48, weight: .bold))
                .foregroundStyle(Theme.onBright)
                .frame(width: 130, height: 130)
                .background(Theme.orange, in: Circle())

            Text("Couldn't Create Share Link")
                .font(.block(.title2, .black))

            Text(message)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)

            Button("Try Again") {
                Task { await createShare() }
            }
            .buttonStyle(.block)

            Button("Open iCloud Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            }
            .foregroundStyle(.secondary)
        }
    }

    private var isCopied: Bool {
        if case .copied = phase { return true }
        return false
    }

    // MARK: - Share creation

    private func createShare(fresh: Bool = false) async {
        phase = .creating
        do {
            phase = .ready(try await coordinator.inviteURL(fresh: fresh))
        } catch {
            phase = .error(CloudKitSharingCoordinator.friendlyMessage(for: error))
        }
    }
}
