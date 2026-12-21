//
//  PantryService.swift
//  KitchenOS
//
import Foundation
import SwiftData
import UIKit
import UserNotifications

@Observable
final class PantryService {
    static let shared = PantryService()

    /// The last "Cooked", kept for Undo until the next one.
    private(set) var lastCook: CookRecord?

    /// Checking off a shopping item puts it into the pantry.
    var addsCheckedItemsToPantry: Bool {
        didSet { UserDefaults.standard.set(addsCheckedItemsToPantry, forKey: Keys.addsChecked) }
    }

    /// Morning notification listing what expires tomorrow. Off by default.
    var expiryRemindersEnabled: Bool {
        didSet { UserDefaults.standard.set(expiryRemindersEnabled, forKey: Keys.reminders) }
    }

    private enum Keys {
        static let addsChecked = "pantryAddsCheckedShoppingItems"
        static let reminders = "pantryExpiryReminders"
    }

    private init() {
        let defaults = UserDefaults.standard
        addsCheckedItemsToPantry = defaults.object(forKey: Keys.addsChecked) as? Bool ?? true
        expiryRemindersEnabled = defaults.bool(forKey: Keys.reminders)
    }

    // MARK: Stock

    @discardableResult
    func add(_ addition: PantryAddition, in context: ModelContext) -> PantryItem {
        PantryStock.add(addition, in: context)
    }

    func update(_ item: PantryItem, name: String, amount: Double, unit: Unit, area: PantryArea,
                useBy: Date?, isStaple: Bool) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty, trimmed != item.name { item.rename(trimmed) }
        item.amount = max(0, amount)
        item.unit = unit
        item.area = area
        item.useBy = useBy
        item.isStaple = isStaple
    }

    func remove(_ item: PantryItem, in context: ModelContext) {
        context.delete(item)
    }

    /// "Ran out": puts it on the shopping list. Staples stay (marked out), others leave the pantry.
    func markOut(_ item: PantryItem, in context: ModelContext) {
        let hasAmount = item.amount > 0 && !item.isStaple
        ShoppingListAggregator.add(name: item.name, amount: hasAmount ? item.amount : 1,
                                   unit: hasAmount ? item.unit : .piece, to: context)
        if item.isStaple {
            item.isOut = true
        } else {
            context.delete(item)
        }
    }

    func useSoon(in context: ModelContext, now: Date = Date()) -> [PantryItem] {
        PantryStock.useSoon(PantryStock.items(in: context), now: now)
    }

    // MARK: Receipts

    /// OCR of all photos (in order), then cloud → on-device model → rules.
    func scanReceipt(images: [UIImage]) async throws -> ReceiptScanResult {
        var lines: [String] = []
        for image in images {
            lines += try await TextRecognizer.receiptRows(in: image)
        }
        return await ingestReceipt(lines: lines)
    }

    func ingestReceipt(lines: [String]) async -> ReceiptScanResult {
        let language = RecipeLanguage.current.resolvedLanguageName
        let cloud: ReceiptIngest.CloudParser? = MealOSAPIClient.isAvailable
            ? { try await MealOSAPIClient.shared.parseReceipt(lines: $0, language: language) }
            : nil
        let onDevice: ReceiptIngest.DeviceParser? = OnDeviceModel.isAvailable
            ? { try await OnDeviceModel.parseReceipt(lines: $0) }
            : nil
        return await ReceiptIngest.run(lines: lines, cloud: cloud, onDevice: onDevice)
    }

    /// Saves the selected candidates; returns how many were added.
    @discardableResult
    func commit(_ candidates: [ReceiptCandidate], in context: ModelContext) -> Int {
        let chosen = candidates.filter(\.isSelected)
        for candidate in chosen {
            PantryStock.add(candidate.addition, in: context)
        }
        rescheduleExpiryReminders(in: context)
        return chosen.count
    }

    // MARK: Cooking

    func canCook(_ meal: PlannedMeal) -> Bool {
        meal.cookedAt == nil && meal.recipe != nil && (meal.cookingType ?? .homeCooked) == .homeCooked
    }

    /// Deducts the meal's ingredients; nil when it can't be cooked (no recipe, already cooked).
    @discardableResult
    func cook(_ meal: PlannedMeal, in context: ModelContext) -> CookRecord? {
        guard canCook(meal), let record = PantryCooking.cook(meal, in: context) else { return nil }
        lastCook = record
        return record
    }

    func undoCook(in context: ModelContext) {
        guard let record = lastCook else { return }
        PantryCooking.undo(record, in: context)
        lastCook = nil
    }

    func clearUndo() { lastCook = nil }

    func mealWillBeDeleted(_ meal: PlannedMeal) {
        if lastCook?.mealID == meal.persistentModelID { lastCook = nil }
    }

    // MARK: Shopping list

    @discardableResult
    func rebuildShoppingList(from start: Date = Date(), days: Int = 7, in context: ModelContext) -> ShoppingListBuilder.Summary {
        let meals = ShoppingListBuilder.plannedMeals(from: start, days: days, in: context)
        return ShoppingListBuilder.rebuild(for: meals, in: context)
    }

    func syncCheckedShoppingItems(_ items: [ShoppingItem], in context: ModelContext) {
        guard addsCheckedItemsToPantry else { return }
        ShoppingListBuilder.syncCheckedItems(items, in: context)
    }

    // MARK: Expiry reminders

    func setExpiryReminders(_ enabled: Bool, in context: ModelContext) async {
        if enabled {
            let granted = (try? await UNUserNotificationCenter.current()
                .requestAuthorization(options: [.alert, .sound])) ?? false
            expiryRemindersEnabled = granted
        } else {
            expiryRemindersEnabled = false
        }
        rescheduleExpiryReminders(in: context)
    }

    /// Replaces the pending morning digests with ones for the current stock.
    func rescheduleExpiryReminders(in context: ModelContext, now: Date = Date()) {
        let center = UNUserNotificationCenter.current()
        let digests = expiryRemindersEnabled
            ? ExpiryDigest.plan(PantryStock.items(in: context), now: now)
            : []
        center.getPendingNotificationRequests { pending in
            let stale = pending.map(\.identifier).filter { $0.hasPrefix(ExpiryDigest.idPrefix) }
            center.removePendingNotificationRequests(withIdentifiers: stale)
            for digest in digests {
                let content = UNMutableNotificationContent()
                content.title = "Use soon"
                content.body = digest.body
                let components = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: digest.fireDate)
                let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
                center.add(UNNotificationRequest(identifier: digest.id, content: content, trigger: trigger))
            }
        }
    }
}

/// Morning notifications are scheduled ahead with fixed text, one per day that has
/// something expiring the next day.
enum ExpiryDigest {
    static let idPrefix = "pantry-expiry-"

    struct Digest: Equatable {
        let id: String
        let fireDate: Date
        let body: String
    }

    static func plan(_ items: [PantryItem], now: Date, days: Int = 7, hour: Int = 8,
                     calendar: Calendar = .current) -> [Digest] {
        let entries = items.filter { !$0.isOut }.compactMap { item in item.useBy.map { (item.name, $0) } }
        return plan(entries, now: now, days: days, hour: hour, calendar: calendar)
    }

    static func plan(_ entries: [(name: String, useBy: Date)], now: Date, days: Int = 7, hour: Int = 8,
                     calendar: Calendar = .current) -> [Digest] {
        let today = calendar.startOfDay(for: now)
        return (0..<days).compactMap { offset in
            guard let day = calendar.date(byAdding: .day, value: offset, to: today),
                  let fire = calendar.date(bySettingHour: hour, minute: 0, second: 0, of: day),
                  fire > now,
                  let tomorrow = calendar.date(byAdding: .day, value: 1, to: day) else { return nil }
            let names = entries
                .filter { calendar.isDate($0.useBy, inSameDayAs: tomorrow) }
                .map(\.name)
                .sorted()
            guard !names.isEmpty else { return nil }
            let stamp = day.formatted(.iso8601.year().month().day())
            return Digest(id: idPrefix + stamp, fireDate: fire, body: names.joined(separator: ", ") + " expire tomorrow.")
        }
    }
}
