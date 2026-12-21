//
//  CloudSharingView.swift
//  KitchenOS
//
//  Created by Daniel Gergely on 5/18/26.
//

import SwiftUI
import CloudKit

// Wraps UICloudSharingController's management UI for an existing share
// (add people by contact, remove them, change permissions).
struct CloudSharingView: UIViewControllerRepresentable {

    enum Mode {
        case manage(share: CKShare, container: CKContainer)
    }

    let mode: Mode
    var onDone: (() -> Void)? = nil
    var onError: ((String) -> Void)? = nil

    func makeUIViewController(context: Context) -> UICloudSharingController {
        let ctrl: UICloudSharingController
        switch mode {
        case .manage(let share, let container):
            ctrl = UICloudSharingController(share: share, container: container)
        }
        // .allowPrivate keeps the share invite-only: the UI can't switch it to "anyone with the link".
        ctrl.availablePermissions = [.allowPrivate, .allowReadWrite, .allowReadOnly]
        ctrl.delegate = context.coordinator
        return ctrl
    }

    func updateUIViewController(_ uiViewController: UICloudSharingController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(onDone: onDone, onError: onError) }

    final class Coordinator: NSObject, UICloudSharingControllerDelegate {
        let onDone: (() -> Void)?
        let onError: ((String) -> Void)?
        init(onDone: (() -> Void)?, onError: ((String) -> Void)?) {
            self.onDone = onDone
            self.onError = onError
        }

        func cloudSharingController(_ csc: UICloudSharingController, failedToSaveShareWithError error: Error) {
            onError?(CloudKitSharingCoordinator.friendlyMessage(for: error))
        }

        func itemTitle(for csc: UICloudSharingController) -> String? { "My Meal Plan" }

        func cloudSharingControllerDidSaveShare(_ csc: UICloudSharingController) {
            onDone?()
        }

        func cloudSharingControllerDidStopSharing(_ csc: UICloudSharingController) {
            onDone?()
        }
    }
}
