import Foundation
import Security

/// Keeps `PersistedState` in one generic-password Keychain item, readable after the
/// first unlock and never synced or migrated to another device.
///
/// Keychain items survive app deletion, so on the first run after an install (no
/// `UserDefaults` flag for this service yet) the item is deleted.
final class KeychainGroupStore: GroupStore, @unchecked Sendable {
    // @unchecked: only immutable properties; the Keychain API is thread-safe.

    private static let account = "state"

    private let service: String

    init(service: String, defaults: UserDefaults = .standard) {
        self.service = service
        let installedKey = "\(service).installed"
        if defaults.object(forKey: installedKey) == nil {
            deleteItem()
            defaults.set(true, forKey: installedKey)
            Log.engine.info("first run after install: stored group state cleared")
        }
    }

    func load() -> PersistedState? {
        var query = baseQuery()
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess else {
            if status != errSecItemNotFound {
                Log.engine.error("keychain read failed: \(status, privacy: .public)")
            }
            return nil
        }
        guard let data = result as? Data else { return nil }
        do {
            return try JSONDecoder().decode(PersistedState.self, from: data)
        } catch {
            Log.engine.error("stored group state is unreadable; ignoring it")
            return nil
        }
    }

    func save(_ state: PersistedState) {
        let data: Data
        do {
            data = try JSONEncoder().encode(state)
        } catch {
            Log.engine.error("group state could not be encoded")
            return
        }
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        var status = SecItemUpdate(baseQuery() as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var item = baseQuery()
            item.merge(attributes) { _, new in new }
            status = SecItemAdd(item as CFDictionary, nil)
        }
        if status != errSecSuccess {
            Log.engine.error("keychain write failed: \(status, privacy: .public)")
        }
    }

    private func deleteItem() {
        let status = SecItemDelete(baseQuery() as CFDictionary)
        if status != errSecSuccess, status != errSecItemNotFound {
            Log.engine.error("keychain delete failed: \(status, privacy: .public)")
        }
    }

    private func baseQuery() -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: Self.account,
        ]
    }
}
