//
//  CloudKitSharingCoordinator.swift
//  KitchenOS
//
//  Created by Daniel Gergely on 5/18/26.
//

import Foundation
import CloudKit
import SwiftUI

// Manages sharing the household meal plan via CloudKit zone-level sharing.
//
// The share covers the dedicated zone "KitchenOS.sharedPlan" (see SharedPlanService)
// — NOT SwiftData's own "com.apple.coredata.cloudkit.zone". Keeping them separate
// means NSPersistentCloudKitContainer never competes with us over the same records.
// A zone-level CKShare makes every record in that zone accessible to all accepted
// participants, which is the "one shared plan per household" model we want.
//
// The one real requirement: the user must be signed into iCloud (Settings → Apple ID).
// The zone itself is created on demand when the share is set up.
@Observable
final class CloudKitSharingCoordinator {

    static let shared = CloudKitSharingCoordinator()

    static let containerIdentifier = CloudKitAvailability.containerIdentifier

    // nil when the build has no iCloud entitlement (see CloudKitAvailability).
    // Every entry point below no-ops in that case rather than trapping.
    @ObservationIgnored private let container = CloudKitAvailability.container

    // Dedicated zone for the collaborative shared plan — separate from SwiftData's zone
    // so NSPersistentCloudKitContainer never interferes with reads/writes here.
    static let sharedPlanZoneID = CKRecordZone.ID(
        zoneName: SharedPlanService.zoneName,
        ownerName: CKCurrentUserDefaultName
    )

    private let shareRecordIDKey = "kitchenOS.shareRecordID"

    private(set) var shareURL: URL?
    private(set) var currentShare: CKShare?
    private(set) var isOwner: Bool = true
    private(set) var participants: [CKShare.Participant] = []
    private(set) var isLoading: Bool = false
    private(set) var errorMessage: String?
    private(set) var iCloudStatus: CKAccountStatus = .couldNotDetermine

    // MARK: - Public API

    /// Returns the zone-level CKShare, creating it (and its zone) on first use.
    /// This is the single share-creation path; the callback variant below wraps it.
    @discardableResult
    func loadOrCreateShare() async throws -> CKShare {
        guard let container else {
            throw NSError(domain: "CloudKitSharing", code: 3, userInfo: [
                NSLocalizedDescriptionKey: CloudKitAvailability.unavailableMessage
            ])
        }

        if let existing = try await fetchPersistedShare() {
            applyShare(existing)
            return existing
        }

        let status = try await container.accountStatus()
        iCloudStatus = status
        guard status == .available else {
            throw NSError(domain: "CloudKitSharing", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "Not signed in to iCloud. Go to Settings → Apple ID."
            ])
        }

        let zone = CKRecordZone(zoneID: Self.sharedPlanZoneID)
        _ = try await container.privateCloudDatabase.save(zone)

        let share = CKShare(recordZoneID: Self.sharedPlanZoneID)
        share[CKShare.SystemFieldKey.title] = "My Meal Plan" as CKRecordValue
        // Invite-only: people join through a one-time link per person (see inviteURL)
        // or by being added in Manage Access. The plain share URL admits no one.
        share.publicPermission = .none

        let saved = try await save(share)
        await SharedPlanSubscriptions.ensureSubscribed(isOwner: true)
        return saved
    }

    /// True for shares created before invite-only: anyone holding the link can join.
    var isLinkPublic: Bool {
        guard let share = currentShare else { return false }
        return share.publicPermission != .none
    }

    /// A link that lets exactly one person join. An unused link is reused unless
    /// `fresh` is set, so reopening the sheet doesn't pile up pending invites.
    func inviteURL(fresh: Bool = false) async throws -> URL {
        let share = try await loadOrCreateShare()
        if share.publicPermission != .none {
            guard let url = share.url else { throw Self.noLinkError }
            return url
        }
        if !fresh, let pending = share.participants.first(where: Self.isUnusedInviteLink),
           let url = share.oneTimeURL(for: pending.participantID) {
            return url
        }
        let participant = CKShare.Participant.oneTimeURLParticipant()
        participant.permission = .readWrite
        share.addParticipant(participant)
        let saved = try await save(share)
        guard let url = saved.oneTimeURL(for: participant.participantID)
                ?? saved.participants.last(where: Self.isUnusedInviteLink).flatMap({ saved.oneTimeURL(for: $0.participantID) })
        else { throw Self.noLinkError }
        return url
    }

    /// Switches a link-based share to invite-only. CloudKit removes everyone who
    /// joined through the public link when the share is saved this way, so they
    /// need a new invite afterwards.
    func makeInviteOnly() async {
        guard let share = currentShare, share.publicPermission != .none else { return }
        isLoading = true
        defer { isLoading = false }
        share.publicPermission = .none
        do {
            try await save(share)
        } catch {
            errorMessage = Self.friendlyMessage(for: error)
            await refreshShare()
        }
    }

    static func isUnusedInviteLink(_ participant: CKShare.Participant) -> Bool {
        participant.role != .owner
            && participant.acceptanceStatus == .pending
            && participant.userIdentity.lookupInfo == nil
    }

    private static let noLinkError = NSError(domain: "CloudKitSharing", code: 4, userInfo: [
        NSLocalizedDescriptionKey: "iCloud didn't return an invite link. Try again in a moment."
    ])

    @discardableResult
    private func save(_ share: CKShare) async throws -> CKShare {
        guard let container else {
            throw NSError(domain: "CloudKitSharing", code: 3, userInfo: [
                NSLocalizedDescriptionKey: CloudKitAvailability.unavailableMessage
            ])
        }
        let results = try await container.privateCloudDatabase.modifyRecords(saving: [share], deleting: [])
        guard let saved = try results.saveResults[share.recordID]?.get() as? CKShare else {
            throw NSError(domain: "CloudKitSharing", code: 2, userInfo: [
                NSLocalizedDescriptionKey: "Share record was not returned after save."
            ])
        }
        applyShare(saved)
        return saved
    }

    func checkAccountStatus() async {
        guard let container else { iCloudStatus = .noAccount; return }
        do {
            iCloudStatus = try await container.accountStatus()
        } catch {
            iCloudStatus = .couldNotDetermine
        }
    }

    /// Reconnects to a previously created share without creating a new one.
    /// Call on `.onAppear` so the sharing UI reflects an existing share.
    func refreshExistingShare() async {
        guard let container else { return }
        errorMessage = nil
        if let existing = try? await fetchPersistedShare() {
            applyShare(existing)
        }
        iCloudStatus = (try? await container.accountStatus()) ?? .couldNotDetermine
    }

    /// Reload participant list and share URL from CloudKit.
    func refreshShare(reportingError message: String? = nil) async {
        if let message { errorMessage = message }
        guard let container, let share = currentShare else { return }
        do {
            if let refreshed = try await container.privateCloudDatabase.record(for: share.recordID) as? CKShare {
                applyShare(refreshed)
            }
        } catch let ckError as CKError where ckError.code == .unknownItem {
            // Stopped from Manage Access or another device.
            clearShare()
        } catch {
            errorMessage = Self.friendlyMessage(for: error)
        }
    }

    func stopSharing() async {
        guard let container, let share = currentShare else { return }
        isLoading = true
        defer { isLoading = false }

        do {
            try await container.privateCloudDatabase.deleteRecord(withID: share.recordID)
            clearShare()
        } catch let ckError as CKError where ckError.code == .unknownItem {
            clearShare()
        } catch {
            errorMessage = Self.friendlyMessage(for: error)
        }
    }

    /// Removes a person (or revokes an unused invite link). Only possible on an
    /// invite-only share; CloudKit doesn't allow editing participants of a public one.
    func remove(participant: CKShare.Participant) async {
        guard let share = currentShare, share.publicPermission == .none else { return }
        share.removeParticipant(participant)
        do {
            try await save(share)
        } catch {
            errorMessage = Self.friendlyMessage(for: error)
            await refreshShare()
        }
    }

    /// True when this device created the share, i.e. it owns the shared-plan zone.
    /// (A device that accepted someone else's share is never the owner.)
    var ownsSharedPlan: Bool {
        currentShare != nil && !SharedPlanService.shared.hasAcceptedShare
    }

    /// True when the user takes part in a shared plan, from either side.
    var isInSharedPlan: Bool {
        SharedPlanService.shared.hasAcceptedShare || ownsSharedPlan
    }

    var canEdit: Bool {
        guard let participant = currentShare?.currentUserParticipant else { return true }
        return participant.permission == .readWrite || participant.role == .owner
    }

    // MARK: - Private

    /// Returns the existing CKShare, checking UserDefaults first then scanning the zone
    /// directly on the server. The zone scan handles reinstalls where UserDefaults was cleared.
    private func fetchPersistedShare() async throws -> CKShare? {
        guard let container else { return nil }

        // 1. Fast path: cached record ID in UserDefaults
        if let data = UserDefaults.standard.data(forKey: shareRecordIDKey),
           let recordID = try? NSKeyedUnarchiver.unarchivedObject(ofClass: CKRecord.ID.self, from: data) {
            do {
                let record = try await container.privateCloudDatabase.record(for: recordID)
                return record as? CKShare
            } catch let ckError as CKError where ckError.code == .unknownItem {
                UserDefaults.standard.removeObject(forKey: shareRecordIDKey)
            }
        }

        // 2. Slow path: UserDefaults was cleared (reinstall). Scan the private zone for
        //    the existing CKShare record — zone-level shares live in the zone itself.
        return try await fetchShareFromZone()
    }

    /// Fetches the CKShare record from the dedicated shared-plan zone by scanning all
    /// zone records with a nil server token. Returns nil if the zone doesn't exist yet.
    private func fetchShareFromZone() async throws -> CKShare? {
        guard let container else { return nil }

        final class State {
            var share: CKShare?
            var nextToken: CKServerChangeToken?
            var moreComing = false
        }
        var serverToken: CKServerChangeToken? = nil

        repeat {
            let state = State()
            let config = CKFetchRecordZoneChangesOperation.ZoneConfiguration()
            config.previousServerChangeToken = serverToken

            let op = CKFetchRecordZoneChangesOperation(
                recordZoneIDs: [Self.sharedPlanZoneID],
                configurationsByRecordZoneID: [Self.sharedPlanZoneID: config]
            )

            op.recordWasChangedBlock = { _, result in
                if let s = (try? result.get()) as? CKShare { state.share = s }
            }
            op.recordZoneFetchResultBlock = { _, result in
                if case .success(let (token, _, more)) = result {
                    state.nextToken = token
                    state.moreComing = more
                }
            }

            do {
                try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
                    op.fetchRecordZoneChangesResultBlock = { (result: Result<Void, Error>) in
                        switch result {
                        case .success:          cont.resume()
                        case .failure(let err): cont.resume(throwing: err)
                        }
                    }
                    container.privateCloudDatabase.add(op)
                }
            } catch let ckError as CKError where ckError.code == .zoneNotFound {
                return nil  // Zone doesn't exist yet — no share stored
            }

            if let found = state.share { return found }
            if !state.moreComing { break }
            serverToken = state.nextToken
        } while true

        return nil
    }

    private func clearShare() {
        UserDefaults.standard.removeObject(forKey: shareRecordIDKey)
        currentShare = nil
        shareURL = nil
        participants = []
        isOwner = true
    }

    private func applyShare(_ share: CKShare) {
        currentShare = share
        shareURL = share.url
        participants = share.participants
        isOwner = share.currentUserParticipant?.role == .owner

        if let data = try? NSKeyedArchiver.archivedData(withRootObject: share.recordID, requiringSecureCoding: true) {
            UserDefaults.standard.set(data, forKey: shareRecordIDKey)
        }
    }

    /// Turns a CloudKit error into something a person can act on.
    /// Shared with the share sheet so both surfaces say the same thing.
    static func friendlyMessage(for error: Error) -> String {
        if let ckError = error as? CKError {
            switch ckError.code {
            case .notAuthenticated:
                return "Not signed in to iCloud. Go to Settings → Apple ID and sign in."
            case .networkUnavailable, .networkFailure:
                return "No internet connection. Please try again."
            case .serverRejectedRequest:
                // This usually means the zone doesn't have records yet.
                let detail = ckError.userInfo[NSLocalizedDescriptionKey] as? String ?? ""
                return "iCloud couldn't create the share. Make sure you've added at least one recipe or meal, wait a moment for iCloud sync, then try again. (\(ckError.errorCode)\(detail.isEmpty ? "" : ": \(detail)"))"
            case .quotaExceeded:
                return "iCloud storage is full. Free up space and try again."
            case .zoneNotFound:
                return "iCloud zone not ready yet. Add some data and wait a moment for the first sync, then try again."
            case .unknownItem:
                return "The previous share link expired. Please tap Share again to create a new one."
            default:
                return SharedPlanFailure.message(for: ckError)
            }
        }
        return error.localizedDescription
    }
}
