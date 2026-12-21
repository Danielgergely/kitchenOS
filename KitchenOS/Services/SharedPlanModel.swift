//
//  SharedPlanModel.swift
//  KitchenOS
//
//  The CloudKit-free (or CloudKit-record-only) pieces of the shared plan, kept
//  apart from SharedPlanService so they can be unit tested without a container.
//

import Foundation
import CloudKit

// MARK: - Record ⇄ entry

enum SharedMealKey {
    static let recordType = "SharedMeal"
    static let date = "date"
    static let mealType = "mealType"
    static let title = "title"
    static let notes = "notes"
    static let recipeData = "recipeData"
    static let thumbnail = "thumbnail"
    static let guestCount = "guestCount"
    /// JSON map voter key → `SharedVote` (String field).
    static let votes = "votes"
}

// MARK: - Votes

/// One participant's 👍/👎 on a shared meal. Value 0 = cleared, kept so its time still counts.
struct SharedVote: Codable, Equatable {
    var name: String
    var value: Int
    var at: Date
}

enum SharedVotes {
    static func decode(_ json: String?) -> [String: SharedVote] {
        guard let data = json?.data(using: .utf8),
              let map = try? JSONDecoder().decode([String: SharedVote].self, from: data) else { return [:] }
        return map
    }

    static func encode(_ votes: [String: SharedVote]) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return (try? encoder.encode(votes)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
    }

    /// Sets one voter's entry; a newer entry already there (their other device) wins.
    static func merge(_ votes: [String: SharedVote], key: String, vote: SharedVote) -> [String: SharedVote] {
        var merged = votes
        if let existing = votes[key], existing.at > vote.at { return merged }
        merged[key] = vote
        return merged
    }

    /// Voters with a 👍 or 👎, sorted by name.
    static func active(_ votes: [String: SharedVote]?) -> [(key: String, vote: SharedVote)] {
        (votes ?? [:]).filter { $0.value.value != 0 }.map { ($0.key, $0.value) }.sorted { $0.vote.name < $1.vote.name }
    }
}

struct SharedMealEntry: Identifiable, Codable, Equatable {
    let id: String
    var date: Date
    var mealType: MealType
    var recipeTitle: String?
    var notes: String
    var guestCount: Int?
    var sharedRecipeData: Data?
    var imageData: Data?
    /// Optional so caches written before votes existed still decode.
    var votes: [String: SharedVote]?
    /// The record's system fields (change tag etc.), so an edit can be saved with
    /// `.ifServerRecordUnchanged` without fetching the record first.
    var systemFields: Data?

    init?(record: CKRecord) {
        guard record.recordType == SharedMealKey.recordType,
              let date = record[SharedMealKey.date] as? Date else { return nil }
        let snapshot = record[SharedMealKey.recipeData] as? Data
        id = record.recordID.recordName
        self.date = date
        mealType = (record[SharedMealKey.mealType] as? String).flatMap(MealType.init(rawValue:)) ?? .dinner
        recipeTitle = record[SharedMealKey.title] as? String
        notes = record[SharedMealKey.notes] as? String ?? ""
        guestCount = (record[SharedMealKey.guestCount] as? NSNumber)?.intValue
        sharedRecipeData = snapshot
        // Records written before the thumbnail field carry the full image in the snapshot.
        imageData = record[SharedMealKey.thumbnail] as? Data
            ?? TransferRecipe.decode(from: snapshot)?.imageData
        votes = SharedVotes.decode(record[SharedMealKey.votes] as? String)
        systemFields = Self.archiveSystemFields(of: record)
    }

    /// The entry after `edit` was saved as `saved`. A save returns only the fields that
    /// were sent, so unedited fields come from this (cached) entry.
    func applying(_ edit: SharedMealEdit, saved: CKRecord) -> SharedMealEntry {
        var entry = self
        if edit.date != nil, let date = saved[SharedMealKey.date] as? Date { entry.date = date }
        if let mealType = edit.mealType { entry.mealType = mealType }
        if let notes = edit.notes { entry.notes = notes }
        if let guests = edit.guestCount { entry.guestCount = guests > 0 ? guests : nil }
        if edit.recipe != nil {
            entry.recipeTitle = saved[SharedMealKey.title] as? String
            entry.sharedRecipeData = saved[SharedMealKey.recipeData] as? Data
            entry.imageData = saved[SharedMealKey.thumbnail] as? Data
        }
        if edit.vote != nil { entry.votes = SharedVotes.decode(saved[SharedMealKey.votes] as? String) }
        entry.systemFields = Self.archiveSystemFields(of: saved)
        return entry
    }

    static func archiveSystemFields(of record: CKRecord) -> Data {
        let coder = NSKeyedArchiver(requiringSecureCoding: true)
        record.encodeSystemFields(with: coder)
        coder.finishEncoding()
        return coder.encodedData
    }

    /// An empty record carrying only the saved system fields (record ID, change tag).
    func recordFromSystemFields() -> CKRecord? {
        guard let systemFields,
              let coder = try? NSKeyedUnarchiver(forReadingFrom: systemFields) else { return nil }
        coder.requiresSecureCoding = true
        defer { coder.finishDecoding() }
        return CKRecord(coder: coder)
    }
}

// MARK: - Edits

/// The fields a person changed on a shared meal. Only these are written, so on a
/// conflict they win and everything else keeps the other person's value.
struct SharedMealEdit: Equatable {
    struct RecipeChange: Equatable {
        var title: String?
        /// Full snapshot from `DataExchangeService.snapshotRecipe`; nil for a custom meal.
        var recipeData: Data?
    }

    var date: Date?
    var mealType: MealType?
    var recipe: RecipeChange?
    var notes: String?
    /// 0 clears the count.
    var guestCount: Int?
    /// One voter's change. Merged into the record's map, so it needs the full record, not system fields only.
    var vote: VoteChange?

    struct VoteChange: Equatable {
        var key: String
        var vote: SharedVote
    }

    var isEmpty: Bool { self == SharedMealEdit() }

    func apply(to record: CKRecord) {
        if let date { record[SharedMealKey.date] = Calendar.current.startOfDay(for: date) as CKRecordValue }
        if let mealType { record[SharedMealKey.mealType] = mealType.rawValue as CKRecordValue }
        if let notes { record[SharedMealKey.notes] = notes as CKRecordValue }
        if let guestCount {
            record[SharedMealKey.guestCount] = guestCount > 0 ? guestCount as CKRecordValue : nil
        }
        if let recipe {
            let title = recipe.title?.trimmingCharacters(in: .whitespacesAndNewlines)
            record[SharedMealKey.title] = (title?.isEmpty == false ? title : nil) as CKRecordValue?
            let payload = SharedMealPayload.prepare(recipeData: recipe.recipeData)
            record[SharedMealKey.recipeData] = payload.snapshot as CKRecordValue?
            record[SharedMealKey.thumbnail] = payload.thumbnail as CKRecordValue?
        }
        if let vote {
            let current = SharedVotes.decode(record[SharedMealKey.votes] as? String)
            record[SharedMealKey.votes] = SharedVotes.encode(SharedVotes.merge(current, key: vote.key, vote: vote.vote)) as CKRecordValue
        }
    }

    /// Saves `record` with the edit applied. When someone else changed the record in
    /// the meantime, re-applies the edit on top of their version and tries again.
    static func saveResolvingConflicts(
        _ record: CKRecord,
        edit: SharedMealEdit,
        maxAttempts: Int = 3,
        save: (CKRecord) async throws -> CKRecord
    ) async throws -> CKRecord {
        var current = record
        edit.apply(to: current)
        var attempt = 1
        while true {
            do {
                return try await save(current)
            } catch let error as CKError where error.code == .serverRecordChanged && attempt < maxAttempts {
                guard let server = error.serverRecord else { throw error }
                edit.apply(to: server)
                current = server
                attempt += 1
            }
        }
    }
}

// MARK: - Local cache (lets refreshes fetch only what changed)

struct SharedPlanCache: Codable, Equatable {
    var entries: [String: SharedMealEntry] = [:]
    /// Archived `CKServerChangeToken`; nil means "fetch everything".
    var changeToken: Data?

    var meals: [SharedMealEntry] {
        entries.values.sorted { ($0.date, $0.mealType.sortIndex) < ($1.date, $1.mealType.sortIndex) }
    }

    mutating func apply(changed: [SharedMealEntry], deletedIDs: [String]) {
        for entry in changed { entries[entry.id] = entry }
        for id in deletedIDs { entries[id] = nil }
    }

    static func archive(_ token: CKServerChangeToken?) -> Data? {
        token.flatMap { try? NSKeyedArchiver.archivedData(withRootObject: $0, requiringSecureCoding: true) }
    }

    static func unarchiveToken(_ data: Data?) -> CKServerChangeToken? {
        data.flatMap { try? NSKeyedUnarchiver.unarchivedObject(ofClass: CKServerChangeToken.self, from: $0) }
    }
}

/// One cache file per (database scope, zone), so the owner's and a joined plan never mix.
struct SharedPlanCacheStore {
    let directory: URL

    static let standard = SharedPlanCacheStore(
        directory: (FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                    ?? FileManager.default.temporaryDirectory)
            .appendingPathComponent("SharedPlan", isDirectory: true)
    )

    static func key(isOwner: Bool, zoneID: CKRecordZone.ID) -> String {
        "\(isOwner ? "private" : "shared")-\(zoneID.zoneName)-\(zoneID.ownerName)"
    }

    private func url(for key: String) -> URL {
        let safe = key.map { $0.isLetter || $0.isNumber || $0 == "-" ? $0 : "_" }
        return directory.appendingPathComponent(String(safe) + ".json")
    }

    func load(_ key: String) -> SharedPlanCache {
        guard let data = try? Data(contentsOf: url(for: key)),
              let cache = try? JSONDecoder().decode(SharedPlanCache.self, from: data) else { return SharedPlanCache() }
        return cache
    }

    func save(_ cache: SharedPlanCache, for key: String) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(cache) {
            try? data.write(to: url(for: key), options: .atomic)
        }
    }

    func remove(_ key: String) {
        try? FileManager.default.removeItem(at: url(for: key))
    }
}

// MARK: - Joined state (participant side)

struct JoinedPlan: Codable, Equatable {
    var ownerName: String?
    var zoneName: String
    /// nil only for joins recorded before the zone was persisted; resolved on next refresh.
    var zoneOwnerName: String?

    var zoneID: CKRecordZone.ID? {
        zoneOwnerName.map { CKRecordZone.ID(zoneName: zoneName, ownerName: $0) }
    }

    var lostAccessMessage: String {
        if let ownerName, !ownerName.isEmpty { return "You're no longer in \(ownerName)'s plan." }
        return "You're no longer in the shared plan."
    }
}

// MARK: - Errors

nonisolated enum SharedPlanFailure: Equatable {
    /// The share or its zone is gone for us: owner stopped sharing or removed us.
    case lostAccess
    case changeTokenExpired
    case message(String)

    static func classify(_ error: Error) -> SharedPlanFailure {
        guard let ck = error as? CKError else { return .message(error.localizedDescription) }
        switch ck.code {
        case .zoneNotFound, .userDeletedZone:
            return .lostAccess
        case .changeTokenExpired:
            return .changeTokenExpired
        case .partialFailure:
            let inner = (ck.partialErrorsByItemID ?? [:]).values.map(classify)
            if inner.contains(.lostAccess) { return .lostAccess }
            if inner.contains(.changeTokenExpired) { return .changeTokenExpired }
            return inner.first ?? .message(message(for: ck))
        default:
            return .message(message(for: ck))
        }
    }

    static func message(for error: CKError) -> String {
        switch error.code {
        case .notAuthenticated:
            return "Not signed in to iCloud. Go to Settings → Apple ID and sign in."
        case .networkUnavailable, .networkFailure:
            return "No internet connection. Changes to the shared plan will need a connection."
        case .quotaExceeded:
            return "The plan owner's iCloud storage is full, so the shared plan can't be saved."
        case .permissionFailure:
            return "You can view this plan but not change it."
        case .requestRateLimited, .serviceUnavailable, .zoneBusy:
            return "iCloud is busy. Try again in a moment."
        case .limitExceeded:
            return "This meal is too large to share."
        case .serverRecordChanged:
            return "Someone else changed this meal at the same time. Try again."
        case .unknownItem:
            return "This meal was removed by someone else."
        case .accountTemporarilyUnavailable:
            return "iCloud is temporarily unavailable. Check Settings → Apple ID."
        default:
            return error.localizedDescription
        }
    }
}

private extension MealType {
    var sortIndex: Int { MealType.allCases.firstIndex(of: self) ?? 0 }
}
