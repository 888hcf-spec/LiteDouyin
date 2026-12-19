import Foundation
import Security

/// Secret storage abstraction so failure paths are unit-testable.
/// Production uses Keychain; tests inject an in-memory store.
protocol SecretStore {
    @discardableResult func set(_ value: String, for key: String) -> Bool
    func get(_ key: String) -> String?
    @discardableResult func delete(_ key: String) -> Bool
}

/// Keychain-backed secret store. Every operation checks OSStatus; failures
/// are returned to callers instead of being silently swallowed.
/// Accessibility is AfterFirstUnlockThisDeviceOnly: secrets never leave the
/// device via backup/migration and are unavailable before first unlock.
final class KeychainSecretStore: SecretStore {
    private let service = "com.litedouyin.app"
    private(set) var lastStatus: OSStatus = errSecSuccess

    private func baseQuery(_ key: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: key]
    }

    @discardableResult
    func set(_ value: String, for key: String) -> Bool {
        let query = baseQuery(key)
        let deleteStatus = SecItemDelete(query as CFDictionary)
        guard deleteStatus == errSecSuccess || deleteStatus == errSecItemNotFound else {
            lastStatus = deleteStatus
            return false
        }
        var add = query
        add[kSecValueData as String] = Data(value.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(add as CFDictionary, nil)
        lastStatus = status
        return status == errSecSuccess
    }

    func get(_ key: String) -> String? {
        var query = baseQuery(key)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        lastStatus = status
        guard status == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    @discardableResult
    func delete(_ key: String) -> Bool {
        let status = SecItemDelete(baseQuery(key) as CFDictionary)
        lastStatus = status
        return status == errSecSuccess || status == errSecItemNotFound
    }
}

/// In-memory store for unit tests. `failWrites` simulates Keychain errors.
final class InMemorySecretStore: SecretStore {
    var values: [String: String] = [:]
    var failWrites = false
    @discardableResult func set(_ value: String, for key: String) -> Bool {
        if failWrites { return false }
        values[key] = value
        return true
    }
    func get(_ key: String) -> String? { values[key] }
    @discardableResult func delete(_ key: String) -> Bool {
        if failWrites { return false }
        values.removeValue(forKey: key)
        return true
    }
}

/// Facade used across the app. Secrets (API keys, OAuth tokens, client
/// secret) live here only — never in UserDefaults, JSON files, logs, or repo.
enum KeychainStore {
    static let shared: KeychainSecretStore = KeychainSecretStore()
    @discardableResult static func set(_ value: String, for key: String) -> Bool {
        shared.set(value, for: key)
    }
    static func get(_ key: String) -> String? { shared.get(key) }
    @discardableResult static func delete(_ key: String) -> Bool { shared.delete(key) }
}
