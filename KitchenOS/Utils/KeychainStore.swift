//
//  KeychainStore.swift
//  KitchenOS
//
//  Small generic-password wrapper. Items stay on this device (no iCloud Keychain sync):
//  the App Attest key only exists on the device that generated it.
//

import Foundation
import Security

nonisolated enum KeychainStore {
    enum Item: String {
        case appAttestKeyId = "mealos-api-appattest-key"
        case adminToken = "mealos-api-admin-token"
    }

    private static let account = "mealos"

    private static func query(_ item: Item) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: item.rawValue,
            kSecAttrAccount as String: account,
        ]
    }

    static func string(for item: Item) -> String? {
        var query = query(item)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    @discardableResult
    static func set(_ value: String, for item: Item) -> Bool {
        delete(item)
        var attributes = query(item)
        attributes[kSecValueData as String] = Data(value.utf8)
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(attributes as CFDictionary, nil) == errSecSuccess
    }

    static func delete(_ item: Item) {
        SecItemDelete(query(item) as CFDictionary)
    }
}
