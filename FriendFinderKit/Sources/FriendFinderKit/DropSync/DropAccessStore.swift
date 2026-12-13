import Foundation
import Security

/// Where the DJ code held by this phone is kept. Injectable so tests never touch the Keychain.
protocol DropAccessStore: Sendable {
    /// The stored DJ code; nil when none or unreadable.
    func loadCode() -> String?
    /// Stores `code`, or deletes it when nil. Failures are ignored: the code then lasts only
    /// until the app quits.
    func saveCode(_ code: String?)
}

/// The DJ code as one generic-password item in the Keychain, readable after the first unlock,
/// never synced or migrated to another device.
struct KeychainDropAccessStore: DropAccessStore {
    let service: String
    static let account = "dj-code"

    init(service: String = "app.findme.FriendFinderKit.drop") {
        self.service = service
    }

    func loadCode() -> String? {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    func saveCode(_ code: String?) {
        SecItemDelete(baseQuery as CFDictionary)
        guard let code else { return }
        var item = baseQuery
        item[kSecValueData as String] = Data(code.utf8)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(item as CFDictionary, nil)
    }

    private var baseQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: Self.account,
        ]
    }
}
