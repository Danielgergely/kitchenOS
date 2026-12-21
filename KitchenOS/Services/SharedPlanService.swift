//
//  SharedPlanService.swift
//  KitchenOS
//
//  Created by Daniel Gergely on 5/19/26.
//

// Architecture note:
// The shared meal plan lives in a dedicated CloudKit zone "KitchenOS.sharedPlan",
// separate from SwiftData's "com.apple.coredata.cloudkit.zone".
//
// Owner  → reads/writes privateCloudDatabase  zone "KitchenOS.sharedPlan"
// Guest  → reads/writes sharedCloudDatabase   zone "KitchenOS.sharedPlan" (shared TO them)
//
// Record type "SharedMeal": see SharedMealKey. Meals are cached on disk with the
// zone's change token, so a refresh only downloads what changed since the last one.

import Foundation
import CloudKit
import SwiftUI

@Observable
final class SharedPlanService {

    static let shared = SharedPlanService()

    static let zoneName = "KitchenOS.sharedPlan"
    private static let joinedKey = "sharedPlan.joined"
    private static let legacyAcceptedKey = "sharedPlan.hasAccepted"

    // nil when the build has no iCloud entitlement (see CloudKitAvailability);
    // every method below no-ops in that case rather than trapping.
    @ObservationIgnored private let ck = CloudKitAvailability.container
    @ObservationIgnored private let store: SharedPlanCacheStore

    /// Every meal in the current shared plan (all weeks); views filter by day.
    private(set) var meals: [SharedMealEntry] = []
    private(set) var isLoading = false
    private(set) var error: String?
    /// Set when the owner stopped sharing or removed this person. Shown once, then cleared.
    private(set) var lostAccessMessage: String?
    private(set) var joined: JoinedPlan?
    /// This iCloud user's record name: the key of their vote in `SharedMeal.votes`.
    private(set) var voterKey: String?

    @ObservationIgnored private var cache = SharedPlanCache()
    @ObservationIgnored private var cacheKey: String?
    @ObservationIgnored private var isRefreshing = false
    @ObservationIgnored private var refreshAgain = false

    var hasAcceptedShare: Bool { joined != nil }
    var ownerDisplayName: String? { joined?.ownerName }

    init(store: SharedPlanCacheStore = .standard) {
        self.store = store
        let defaults = UserDefaults.standard
        if let data = defaults.data(forKey: Self.joinedKey),
           let saved = try? JSONDecoder().decode(JoinedPlan.self, from: data) {
            joined = saved
        } else if defaults.bool(forKey: Self.legacyAcceptedKey) {
            // Joined before the zone was remembered; the next refresh looks it up.
            joined = JoinedPlan(ownerName: nil, zoneName: Self.zoneName, zoneOwnerName: nil)
        }
    }

    func clearError() { error = nil }
    func dismissLostAccessMessage() { lostAccessMessage = nil }

    // MARK: - Acceptance

    func accept(metadata: CKShare.Metadata) async {
        guard let ck else { return }
        do {
            _ = try await ck.accept(metadata)
            let ownerName = metadata.ownerIdentity.nameComponents.map {
                PersonNameComponentsFormatter.localizedString(from: $0, style: .default)
            }
            let zoneID = metadata.share.recordID.zoneID
            setJoined(JoinedPlan(ownerName: ownerName, zoneName: zoneID.zoneName, zoneOwnerName: zoneID.ownerName))
            lostAccessMessage = nil
            await refresh(isOwner: false)
        } catch {
            show(error)
        }
    }

    /// Leaves the plan on the server too (deleting the share as a participant removes
    /// only that participant), then forgets it locally.
    func leave() async -> Bool {
        guard let ck, let zoneID = joined?.zoneID else {
            forgetJoinedPlan()
            return true
        }
        do {
            let shareID = CKRecord.ID(recordName: CKRecordNameZoneWideShare, zoneID: zoneID)
            try await ck.sharedCloudDatabase.deleteRecord(withID: shareID)
        } catch {
            let failure = SharedPlanFailure.classify(error)
            if case .message(let text) = failure,
               (error as? CKError)?.code != .unknownItem {
                self.error = text
                return false
            }
        }
        forgetJoinedPlan()
        return true
    }

    // MARK: - Fetch

    /// Downloads what changed in the shared zone since the last refresh.
    func refresh(isOwner: Bool) async {
        guard ck != nil, isOwner || hasAcceptedShare else { return }
        if isRefreshing { refreshAgain = true; return }
        isRefreshing = true
        isLoading = true
        defer { isRefreshing = false; isLoading = false }

        repeat {
            refreshAgain = false
            await refreshOnce(isOwner: isOwner)
        } while refreshAgain
    }

    private func refreshOnce(isOwner: Bool) async {
        guard let ck else { return }
        let database = isOwner ? ck.privateCloudDatabase : ck.sharedCloudDatabase
        do {
            guard let zoneID = try await resolveZoneID(isOwner: isOwner) else { return }
            loadCache(isOwner: isOwner, zoneID: zoneID)
            do {
                try await fetchChanges(zoneID: zoneID, in: database)
            } catch where SharedPlanFailure.classify(error) == .changeTokenExpired {
                cache = SharedPlanCache()
                try await fetchChanges(zoneID: zoneID, in: database)
            }
            error = nil
            await SharedPlanSubscriptions.ensureSubscribed(isOwner: isOwner)
        } catch {
            switch SharedPlanFailure.classify(error) {
            case .lostAccess:
                if isOwner {
                    // The owner's zone is only created with the first share.
                    meals = []
                } else {
                    handleLostAccess()
                }
            case .changeTokenExpired:
                self.error = "Couldn't update the shared plan. Pull to try again."
            case .message(let text):
                self.error = text
            }
        }
    }

    // MARK: - Write

    func addMeal(date: Date, mealType: MealType, title: String?, notes: String, recipeData: Data?,
                 guestCount: Int? = nil, isOwner: Bool) async {
        guard let ck else { error = CloudKitAvailability.unavailableMessage; return }
        do {
            guard let zoneID = try await resolveZoneID(isOwner: isOwner) else { return }
            loadCache(isOwner: isOwner, zoneID: zoneID)
            let database = isOwner ? ck.privateCloudDatabase : ck.sharedCloudDatabase

            let record = CKRecord(recordType: SharedMealKey.recordType, recordID: CKRecord.ID(zoneID: zoneID))
            SharedMealEdit(
                date: date, mealType: mealType,
                recipe: .init(title: title, recipeData: recipeData),
                notes: notes, guestCount: guestCount
            ).apply(to: record)

            let saved = try await save(record, in: database, policy: .ifServerRecordUnchanged)
            store(SharedMealEntry(record: saved))
        } catch {
            show(error, isOwner: isOwner)
        }
    }

    /// Writes only the edited fields. If the other person changed the meal meanwhile,
    /// their other changes are kept and these fields win.
    func updateMeal(id: String, edit: SharedMealEdit, isOwner: Bool) async {
        guard let ck else { error = CloudKitAvailability.unavailableMessage; return }
        guard !edit.isEmpty else { return }
        do {
            guard let zoneID = try await resolveZoneID(isOwner: isOwner) else { return }
            loadCache(isOwner: isOwner, zoneID: zoneID)
            let database = isOwner ? ck.privateCloudDatabase : ck.sharedCloudDatabase
            let recordID = CKRecord.ID(recordName: id, zoneID: zoneID)

            let cachedEntry = cache.entries[id]
            let base: CKRecord
            var savedFullRecord: Bool
            if edit.vote == nil, let partial = cachedEntry?.recordFromSystemFields() {
                base = partial
                savedFullRecord = false
            } else {
                base = try await database.record(for: recordID)
                savedFullRecord = true
            }
            let saved = try await SharedMealEdit.saveResolvingConflicts(base, edit: edit) { record in
                if record !== base { savedFullRecord = true }  // conflict: retried on the full server record
                return try await self.save(record, in: database, policy: .ifServerRecordUnchanged)
            }
            if !savedFullRecord, let cachedEntry {
                store(cachedEntry.applying(edit, saved: saved))
            } else {
                store(SharedMealEntry(record: saved))
            }
        } catch {
            if (error as? CKError)?.code == .unknownItem {
                remove(id: id)
            }
            show(error, isOwner: isOwner)
        }
    }

    /// Sets (+1/-1) or clears (0) this person's vote. Only their own entry is written.
    func vote(_ value: Int, on id: String, name: String, isOwner: Bool) async {
        guard let ck else { error = CloudKitAvailability.unavailableMessage; return }
        do {
            let key: String
            if let voterKey {
                key = voterKey
            } else {
                key = try await ck.userRecordID().recordName
                voterKey = key
            }
            let change = SharedMealEdit.VoteChange(key: key, vote: SharedVote(name: name, value: value, at: Date()))
            await updateMeal(id: id, edit: SharedMealEdit(vote: change), isOwner: isOwner)
        } catch {
            show(error, isOwner: isOwner)
        }
    }

    /// Loads `voterKey` so the vote sheet can show which entry is this person's.
    func loadVoterKey() async {
        guard voterKey == nil, let ck else { return }
        voterKey = try? await ck.userRecordID().recordName
    }

    func deleteMeal(id: String, isOwner: Bool) async {
        guard let ck else { error = CloudKitAvailability.unavailableMessage; return }
        do {
            guard let zoneID = try await resolveZoneID(isOwner: isOwner) else { return }
            let database = isOwner ? ck.privateCloudDatabase : ck.sharedCloudDatabase
            do {
                try await database.deleteRecord(withID: CKRecord.ID(recordName: id, zoneID: zoneID))
            } catch let ckError as CKError where ckError.code == .unknownItem {
                // Already gone — someone else deleted it.
            }
            remove(id: id)
        } catch {
            show(error, isOwner: isOwner)
        }
    }

    /// Forgets the joined plan locally (after leaving or losing access).
    func forgetJoinedPlan() {
        if let zoneID = joined?.zoneID {
            store.remove(SharedPlanCacheStore.key(isOwner: false, zoneID: zoneID))
        }
        UserDefaults.standard.removeObject(forKey: Self.joinedKey)
        UserDefaults.standard.removeObject(forKey: Self.legacyAcceptedKey)
        joined = nil
        if cacheKey?.hasPrefix("shared-") == true {
            cache = SharedPlanCache()
            cacheKey = nil
            meals = []
        }
    }

    // MARK: - Private helpers

    private func setJoined(_ plan: JoinedPlan) {
        joined = plan
        if let data = try? JSONEncoder().encode(plan) {
            UserDefaults.standard.set(data, forKey: Self.joinedKey)
        }
        UserDefaults.standard.removeObject(forKey: Self.legacyAcceptedKey)
    }

    private func handleLostAccess() {
        let message = joined?.lostAccessMessage ?? JoinedPlan(zoneName: Self.zoneName).lostAccessMessage
        forgetJoinedPlan()
        lostAccessMessage = message
    }

    private func show(_ error: Error, isOwner: Bool = false) {
        switch SharedPlanFailure.classify(error) {
        case .lostAccess where !isOwner && hasAcceptedShare:
            handleLostAccess()
        case .lostAccess:
            self.error = "The shared plan isn't set up yet."
        case .changeTokenExpired:
            self.error = "Couldn't update the shared plan. Try again."
        case .message(let text):
            self.error = text
        }
    }

    /// The zone this device reads and writes. nil only for an owner who has never shared.
    private func resolveZoneID(isOwner: Bool) async throws -> CKRecordZone.ID? {
        if isOwner { return CloudKitSharingCoordinator.sharedPlanZoneID }
        guard let joined, let ck else { return nil }
        if let zoneID = joined.zoneID { return zoneID }

        // Legacy join without a stored zone: look it up once and remember it.
        let zones = try await ck.sharedCloudDatabase.allRecordZones()
        guard let zone = zones.first(where: { $0.zoneID.zoneName == Self.zoneName }) else {
            throw CKError(.zoneNotFound)
        }
        setJoined(JoinedPlan(ownerName: joined.ownerName, zoneName: zone.zoneID.zoneName,
                             zoneOwnerName: zone.zoneID.ownerName))
        return zone.zoneID
    }

    private func loadCache(isOwner: Bool, zoneID: CKRecordZone.ID) {
        let key = SharedPlanCacheStore.key(isOwner: isOwner, zoneID: zoneID)
        guard key != cacheKey else { return }
        cacheKey = key
        cache = store.load(key)
        meals = cache.meals
    }

    private func commitCache() {
        meals = cache.meals
        if let cacheKey { store.save(cache, for: cacheKey) }
    }

    private func store(_ entry: SharedMealEntry?) {
        guard let entry else { return }
        cache.apply(changed: [entry], deletedIDs: [])
        commitCache()
    }

    private func remove(id: String) {
        cache.apply(changed: [], deletedIDs: [id])
        commitCache()
    }

    private func save(_ record: CKRecord, in database: CKDatabase, policy: CKModifyRecordsOperation.RecordSavePolicy) async throws -> CKRecord {
        let results = try await database.modifyRecords(saving: [record], deleting: [], savePolicy: policy)
        guard let result = results.saveResults[record.recordID] else {
            throw CKError(.internalError)
        }
        return try result.get()
    }

    /// Applies every page of changes since the cached token, saving after each page.
    private func fetchChanges(zoneID: CKRecordZone.ID, in database: CKDatabase) async throws {
        var moreComing = true
        while moreComing {
            let page = try await fetchPage(zoneID: zoneID, token: SharedPlanCache.unarchiveToken(cache.changeToken), in: database)
            cache.apply(changed: page.changed.compactMap(SharedMealEntry.init(record:)),
                        deletedIDs: page.deleted.map(\.recordName))
            cache.changeToken = SharedPlanCache.archive(page.token) ?? cache.changeToken
            commitCache()
            moreComing = page.moreComing
        }
    }

    private func fetchPage(
        zoneID: CKRecordZone.ID,
        token: CKServerChangeToken?,
        in database: CKDatabase
    ) async throws -> (changed: [CKRecord], deleted: [CKRecord.ID], token: CKServerChangeToken?, moreComing: Bool) {

        final class State {
            var changed: [CKRecord] = []
            var deleted: [CKRecord.ID] = []
            var token: CKServerChangeToken?
            var moreComing = false
            var zoneError: Error?
        }
        let state = State()

        let config = CKFetchRecordZoneChangesOperation.ZoneConfiguration()
        config.previousServerChangeToken = token

        let op = CKFetchRecordZoneChangesOperation(
            recordZoneIDs: [zoneID],
            configurationsByRecordZoneID: [zoneID: config]
        )
        op.recordWasChangedBlock = { _, result in
            if let r = try? result.get() { state.changed.append(r) }
        }
        op.recordWithIDWasDeletedBlock = { recordID, _ in
            state.deleted.append(recordID)
        }
        op.recordZoneChangeTokensUpdatedBlock = { _, token, _ in
            if let token { state.token = token }
        }
        op.recordZoneFetchResultBlock = { _, result in
            switch result {
            case .success(let (token, _, more)):
                state.token = token
                state.moreComing = more
            case .failure(let error):
                state.zoneError = error
            }
        }
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            op.fetchRecordZoneChangesResultBlock = { result in
                switch result {
                case .success:          cont.resume()
                case .failure(let err): cont.resume(throwing: err)
                }
            }
            database.add(op)
        }
        if let zoneError = state.zoneError { throw zoneError }
        return (state.changed, state.deleted, state.token, state.moreComing)
    }
}
