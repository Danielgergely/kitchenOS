//
//  SharedPlanSubscriptions.swift
//  KitchenOS
//
//  Silent pushes for the shared plan, so the other person's changes show up
//  without reopening the week view.
//    Owner:       zone subscription on the private shared-plan zone.
//    Participant: database subscription on the shared database (also fires when
//                 the owner stops sharing, which the refresh turns into "lost access").
//

import CloudKit
import UIKit

enum SharedPlanSubscriptions {

    static let ownerSubscriptionID = "sharedPlan-owner-zone"
    static let participantSubscriptionID = "sharedPlan-shared-db"

    private static var subscribed: Set<String> = []

    static func ensureSubscribed(isOwner: Bool) async {
        guard let ck = CloudKitAvailability.container else { return }
        let id = isOwner ? ownerSubscriptionID : participantSubscriptionID
        guard !subscribed.contains(id) else { return }

        let subscription: CKSubscription = isOwner
            ? CKRecordZoneSubscription(zoneID: CloudKitSharingCoordinator.sharedPlanZoneID, subscriptionID: id)
            : CKDatabaseSubscription(subscriptionID: id)
        let info = CKSubscription.NotificationInfo()
        info.shouldSendContentAvailable = true
        subscription.notificationInfo = info

        let database = isOwner ? ck.privateCloudDatabase : ck.sharedCloudDatabase
        do {
            _ = try await database.modifySubscriptions(saving: [subscription], deleting: [])
            subscribed.insert(id)
        } catch {
            // Not fatal: the plan still refreshes on foreground. Retried on the next refresh.
        }
    }

    /// Handles a remote notification if it belongs to the shared plan.
    /// Returns nil for other pushes (e.g. SwiftData's own CloudKit mirroring).
    static func handle(_ userInfo: [AnyHashable: Any]) async -> UIBackgroundFetchResult? {
        guard let note = CKNotification(fromRemoteNotificationDictionary: userInfo),
              let id = note.subscriptionID,
              id == ownerSubscriptionID || id == participantSubscriptionID else { return nil }
        let service = SharedPlanService.shared
        let before = service.meals
        await service.refresh(isOwner: id == ownerSubscriptionID)
        return service.meals == before ? .noData : .newData
    }
}
