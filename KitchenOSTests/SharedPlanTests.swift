//
//  SharedPlanTests.swift
//  KitchenOSTests
//

import Testing
import Foundation
import CloudKit
import UIKit
@testable import KitchenOS

@MainActor
struct SharedMealPayloadTests {

    private func bigImage() -> Data {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 2000, height: 1500))
        let image = renderer.image { ctx in
            for i in 0..<200 {
                UIColor(hue: CGFloat(i) / 200, saturation: 1, brightness: 1, alpha: 1).setFill()
                ctx.fill(CGRect(x: i * 10, y: 0, width: 10, height: 1500))
            }
        }
        return image.pngData()!
    }

    private func recipe(image: Data?) -> TransferRecipe {
        TransferRecipe(
            title: "Risotto", summary: "", instructions: "Stir.", imageData: image,
            typeRawValue: "Main Dish", prepTime: 5, cookTime: 20,
            ingredients: [TransferIngredient(name: "Rice", amount: 200, unitRawValue: "g",
                                             categoryRawValue: "food", desc: nil, icon: nil,
                                             imageData: image, calories: nil, tags: [])],
            tags: [], bookId: nil
        )
    }

    @Test func snapshotDropsAllImagesAndKeepsRecipe() throws {
        let image = bigImage()
        let full = try JSONEncoder().encode(recipe(image: image))

        let payload = SharedMealPayload.prepare(recipeData: full)
        let snapshot = try #require(payload.snapshot)
        let decoded = try #require(TransferRecipe.decode(from: snapshot))
        #expect(decoded.imageData == nil)
        #expect(decoded.ingredients.allSatisfy { $0.imageData == nil })
        #expect(decoded.title == "Risotto")
        #expect(decoded.ingredients.first?.name == "Rice")
        #expect(snapshot.count < 10_000)

        let thumb = try #require(payload.thumbnail)
        #expect(thumb.count < 100_000)
        let thumbImage = try #require(UIImage(data: thumb))
        #expect(max(thumbImage.size.width * thumbImage.scale, thumbImage.size.height * thumbImage.scale) <= 320)
    }

    @Test func noRecipeMeansNoPayload() {
        let payload = SharedMealPayload.prepare(recipeData: nil)
        #expect(payload.snapshot == nil && payload.thumbnail == nil)
    }

    @Test func legacySnapshotWithImageStillDecodes() throws {
        let legacy = try JSONEncoder().encode(recipe(image: Data([1, 2, 3])))
        let decoded = try #require(TransferRecipe.decode(from: legacy))
        #expect(decoded.imageData == Data([1, 2, 3]))
    }
}

@MainActor
struct SharedPlanModelTests {

    private let zone = CKRecordZone.ID(zoneName: "KitchenOS.sharedPlan", ownerName: "_owner")

    private func record(_ name: String = "m1", title: String? = "Soup", notes: String = "") -> CKRecord {
        let rec = CKRecord(recordType: SharedMealKey.recordType, recordID: CKRecord.ID(recordName: name, zoneID: zone))
        rec[SharedMealKey.date] = Calendar.current.startOfDay(for: Date()) as CKRecordValue
        rec[SharedMealKey.mealType] = MealType.lunch.rawValue as CKRecordValue
        rec[SharedMealKey.notes] = notes as CKRecordValue
        rec[SharedMealKey.title] = title as CKRecordValue?
        return rec
    }

    @Test func entryRoundTripsThroughRecordAndSystemFields() throws {
        let entry = try #require(SharedMealEntry(record: record()))
        #expect(entry.mealType == .lunch)
        #expect(entry.recipeTitle == "Soup")
        #expect(entry.guestCount == nil)
        let restored = try #require(entry.recordFromSystemFields())
        #expect(restored.recordID.recordName == "m1")
        #expect(restored.recordID.zoneID == zone)
    }

    @Test func editAfterPartialSaveKeepsUneditedFields() throws {
        let rec = record(notes: "old")
        rec[SharedMealKey.guestCount] = 2 as CKRecordValue
        let entry = try #require(SharedMealEntry(record: rec))

        // What a non-conflicting save returns: system fields plus only the sent fields.
        let partial = try #require(entry.recordFromSystemFields())
        let edit = SharedMealEdit(notes: "new", guestCount: 0)
        edit.apply(to: partial)
        #expect(SharedMealEntry(record: partial) == nil)

        let updated = entry.applying(edit, saved: partial)
        #expect(updated.notes == "new")
        #expect(updated.guestCount == nil)
        #expect(updated.recipeTitle == "Soup")
        #expect(updated.mealType == .lunch)
        #expect(updated.date == entry.date)

        let renamed = entry.applying(SharedMealEdit(recipe: .init(title: "Takeaway", recipeData: nil)), saved: {
            let r = try! #require(entry.recordFromSystemFields())
            SharedMealEdit(recipe: .init(title: "Takeaway", recipeData: nil)).apply(to: r)
            return r
        }())
        #expect(renamed.recipeTitle == "Takeaway")
        #expect(renamed.notes == "old")
    }

    @Test func otherRecordTypesAreIgnored() {
        let other = CKRecord(recordType: "Something", recordID: CKRecord.ID(recordName: "x", zoneID: zone))
        #expect(SharedMealEntry(record: other) == nil)
    }

    @Test func editWritesOnlyChangedFields() {
        let rec = record(notes: "theirs")
        SharedMealEdit(mealType: .dinner, guestCount: 4).apply(to: rec)
        #expect(rec[SharedMealKey.mealType] as? String == MealType.dinner.rawValue)
        #expect((rec[SharedMealKey.guestCount] as? NSNumber)?.intValue == 4)
        #expect(rec[SharedMealKey.notes] as? String == "theirs")
        #expect(rec[SharedMealKey.title] as? String == "Soup")

        SharedMealEdit(guestCount: 0).apply(to: rec)
        #expect(rec[SharedMealKey.guestCount] == nil)

        SharedMealEdit(recipe: .init(title: "Takeaway", recipeData: nil)).apply(to: rec)
        #expect(rec[SharedMealKey.title] as? String == "Takeaway")
        #expect(rec[SharedMealKey.recipeData] == nil)
    }

    @Test func conflictReappliesEditOnServerRecord() async throws {
        let local = record(notes: "old")
        let server = record(notes: "old")
        server[SharedMealKey.mealType] = MealType.breakfast.rawValue as CKRecordValue  // their change
        server[SharedMealKey.title] = "Pasta" as CKRecordValue                          // their change

        var attempts = 0
        let saved = try await SharedMealEdit.saveResolvingConflicts(local, edit: SharedMealEdit(notes: "mine")) { rec in
            attempts += 1
            if attempts == 1 {
                throw CKError(.serverRecordChanged, userInfo: [CKRecordChangedErrorServerRecordKey: server])
            }
            return rec
        }
        #expect(attempts == 2)
        #expect(saved[SharedMealKey.notes] as? String == "mine")
        #expect(saved[SharedMealKey.title] as? String == "Pasta")
        #expect(saved[SharedMealKey.mealType] as? String == MealType.breakfast.rawValue)
    }

    private func vote(_ name: String, _ value: Int, _ at: TimeInterval) -> SharedVote {
        SharedVote(name: name, value: value, at: Date(timeIntervalSince1970: at))
    }

    @Test func voteConflictKeepsEveryoneElsesVotes() async throws {
        let local = record()
        local[SharedMealKey.votes] = SharedVotes.encode(["_mia": vote("Mia", 1, 10)]) as CKRecordValue
        let server = record()  // Tom voted meanwhile; Mia changed hers on another device later.
        server[SharedMealKey.votes] = SharedVotes.encode(["_mia": vote("Mia", -1, 20), "_tom": vote("Tom", 1, 15)]) as CKRecordValue

        let edit = SharedMealEdit(vote: .init(key: "_ana", vote: vote("Ana", 1, 30)))
        var attempts = 0
        let saved = try await SharedMealEdit.saveResolvingConflicts(local, edit: edit) { rec in
            attempts += 1
            if attempts == 1 { throw CKError(.serverRecordChanged, userInfo: [CKRecordChangedErrorServerRecordKey: server]) }
            return rec
        }
        let votes = SharedVotes.decode(saved[SharedMealKey.votes] as? String)
        #expect(votes["_ana"]?.value == 1)
        #expect(votes["_tom"]?.value == 1)
        #expect(votes["_mia"]?.value == -1, "only the changed vote is re-applied")
        let entry = try #require(SharedMealEntry(record: saved))
        #expect(SharedVotes.active(entry.votes).map(\.vote.name) == ["Ana", "Mia", "Tom"])
    }

    @Test func voteLastWriteWinsAndClearKeepsItsTime() {
        let older = vote("Mia", 1, 10), newer = vote("Mia", -1, 20)
        #expect(SharedVotes.merge(["_mia": newer], key: "_mia", vote: older)["_mia"] == newer, "a stale write loses")
        let cleared = SharedVotes.merge(["_mia": older], key: "_mia", vote: vote("Mia", 0, 30))
        #expect(cleared["_mia"]?.value == 0)
        #expect(SharedVotes.active(cleared).isEmpty)
        #expect(SharedVotes.decode("not json").isEmpty)
        #expect(SharedVotes.decode(SharedVotes.encode(cleared)) == cleared)
    }

    @Test func voteEditOnPartialRecordWouldLoseVotes() throws {
        // Why vote edits fetch the full record: a system-fields-only record has no votes to merge into.
        let rec = record()
        rec[SharedMealKey.votes] = SharedVotes.encode(["_tom": vote("Tom", 1, 1)]) as CKRecordValue
        let entry = try #require(SharedMealEntry(record: rec))
        let partial = try #require(entry.recordFromSystemFields())
        #expect(partial[SharedMealKey.votes] == nil)
        let edit = SharedMealEdit(vote: .init(key: "_mia", vote: vote("Mia", 1, 2)))
        edit.apply(to: rec)
        let applied = entry.applying(edit, saved: rec)
        #expect(Set(applied.votes?.keys ?? [:].keys) == ["_tom", "_mia"])
    }

    @Test func cacheWithoutVotesStillDecodes() throws {
        let entry = try #require(SharedMealEntry(record: record()))
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(entry)) as! [String: Any]
        json["votes"] = nil
        let old = try JSONDecoder().decode(SharedMealEntry.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(old.votes == nil)
    }

    @Test func conflictRetriesAreBounded() async {
        var attempts = 0
        await #expect(throws: CKError.self) {
            _ = try await SharedMealEdit.saveResolvingConflicts(record(), edit: SharedMealEdit(notes: "x")) { _ in
                attempts += 1
                throw CKError(.serverRecordChanged, userInfo: [CKRecordChangedErrorServerRecordKey: self.record()])
            }
        }
        #expect(attempts == 3)
    }

    @Test func cacheAppliesChangesAndDeletionsAndPersists() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = SharedPlanCacheStore(directory: dir)
        let key = SharedPlanCacheStore.key(isOwner: false, zoneID: zone)

        var cache = SharedPlanCache()
        let a = try #require(SharedMealEntry(record: record("a")))
        let b = try #require(SharedMealEntry(record: record("b", title: "Salad")))
        cache.apply(changed: [a, b], deletedIDs: [])
        var b2 = b; b2.notes = "edited"
        cache.apply(changed: [b2], deletedIDs: ["a", "unknown"])
        cache.changeToken = Data([9])
        #expect(cache.meals.map(\.id) == ["b"])
        #expect(cache.entries["b"]?.notes == "edited")

        store.save(cache, for: key)
        #expect(store.load(key) == cache)
        #expect(store.load(SharedPlanCacheStore.key(isOwner: true, zoneID: zone)) == SharedPlanCache())
        store.remove(key)
        #expect(store.load(key) == SharedPlanCache())
    }

    @Test func classifiesRevocationTokenExpiryAndPartialFailures() {
        #expect(SharedPlanFailure.classify(CKError(.zoneNotFound)) == .lostAccess)
        #expect(SharedPlanFailure.classify(CKError(.userDeletedZone)) == .lostAccess)
        #expect(SharedPlanFailure.classify(CKError(.changeTokenExpired)) == .changeTokenExpired)
        let partial = CKError(.partialFailure, userInfo: [CKPartialErrorsByItemIDKey: [zone: CKError(.zoneNotFound)]])
        #expect(SharedPlanFailure.classify(partial) == .lostAccess)
        if case .message(let text) = SharedPlanFailure.classify(CKError(.networkUnavailable)) {
            #expect(text.contains("internet"))
        } else {
            Issue.record("network errors must not count as lost access")
        }
        if case .message(let text) = SharedPlanFailure.classify(CKError(.quotaExceeded)) {
            #expect(text.contains("storage"))
        } else {
            Issue.record("quota should be a message")
        }
    }

    @Test func lostAccessMessageUsesOwnerName() {
        #expect(JoinedPlan(ownerName: "Lea", zoneName: "z", zoneOwnerName: "o").lostAccessMessage == "You're no longer in Lea's plan.")
        #expect(JoinedPlan(zoneName: "z").lostAccessMessage == "You're no longer in the shared plan.")
        #expect(JoinedPlan(zoneName: "z").zoneID == nil)
    }
}

@MainActor
struct SharedPlanSubscriptionTests {
    @Test func ignoresPushesThatAreNotOurs() async {
        #expect(await SharedPlanSubscriptions.handle([:]) == nil)
        #expect(await SharedPlanSubscriptions.handle(["aps": ["content-available": 1]]) == nil)
    }
}
