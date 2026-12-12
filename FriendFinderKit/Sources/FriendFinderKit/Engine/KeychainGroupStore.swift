import Foundation
import Security

/// The Keychain calls `KeychainGroupStore` makes, on generic-password items of one
/// service. Injectable so tests can return any status.
protocol KeychainItemStorage: Sendable {
    /// The data of the item for `account`, with the status of the read.
    func read(account: String) -> (status: OSStatus, data: Data?)
    /// Replaces the data of the item for `account`, adding the item when there is none.
    func write(_ data: Data, account: String) -> OSStatus
    /// Deletes every item of the service.
    func deleteAll() -> OSStatus
}

/// `KeychainItemStorage` on the system Keychain. Items are readable after the first
/// unlock and never synced or migrated to another device.
struct SystemKeychainItemStorage: KeychainItemStorage {
    let service: String

    func read(account: String) -> (status: OSStatus, data: Data?) {
        var query = baseQuery(account: account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        return (status, result as? Data)
    }

    func write(_ data: Data, account: String) -> OSStatus {
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        var status = SecItemUpdate(baseQuery(account: account) as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var item = baseQuery(account: account)
            item.merge(attributes) { _, new in new }
            status = SecItemAdd(item as CFDictionary, nil)
        }
        return status
    }

    func deleteAll() -> OSStatus {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
        ]
        return SecItemDelete(query as CFDictionary)
    }

    private func baseQuery(account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }
}

/// Keeps `PersistedState` in one Keychain item.
///
/// `load()` tells "nothing stored" (the item does not exist) apart from "cannot read
/// now" (any other Keychain error, for example before the first unlock after a boot):
/// see `GroupStoreLoad`. A stored blob that no longer decodes is copied aside to a second
/// account before `load()` reports the store empty, so a later save never destroys it.
///
/// Keychain items survive app deletion, so on the first run after an install the
/// service's items are deleted. "First run" means the `UserDefaults` flag for this service
/// is definitely absent, which is only trusted while protected data is available: before
/// the first unlock, `UserDefaults` can read as empty. The check runs once per launch, at
/// the first `load()` (before any read, so it never follows an unavailable load); the
/// flag is set only after the delete succeeded or found nothing. When the delete fails,
/// every load in that launch reports `.unavailable`, and the next launch tries again.
final class KeychainGroupStore: GroupStore, @unchecked Sendable {
    // @unchecked: `installCheck` is guarded by `lock`; the rest is immutable or thread-safe.

    static let account = "state"
    /// Where an undecodable blob is kept instead of being overwritten.
    static let unreadableAccount = "state.unreadable"

    private enum InstallCheck {
        /// Not done yet in this launch.
        case pending
        /// The flag was set, or has just been set after the wipe.
        case done
        /// Protected data was unavailable: no wipe in this launch, the flag stays unset.
        case skipped
        /// The wipe failed: nothing is read or written in this launch.
        case wipeFailed
    }

    private let storage: KeychainItemStorage
    private let environment: AppEnvironment
    private let defaults: UserDefaults
    private let installedKey: String
    private let lock = NSLock()
    private var installCheck = InstallCheck.pending

    /// - Parameters:
    ///   - storage: The Keychain calls; nil means the system Keychain under `service`.
    init(
        service: String,
        environment: AppEnvironment,
        defaults: UserDefaults = .standard,
        storage: KeychainItemStorage? = nil
    ) {
        self.storage = storage ?? SystemKeychainItemStorage(service: service)
        self.environment = environment
        self.defaults = defaults
        self.installedKey = "\(service).installed"
    }

    func load() -> GroupStoreLoad {
        lock.lock()
        defer { lock.unlock() }
        checkInstallLocked()
        guard installCheck != .wipeFailed else { return .unavailable }

        let (status, data) = storage.read(account: Self.account)
        switch status {
        case errSecSuccess:
            guard let data else {
                Log.engine.error("keychain read returned no data")
                return .unavailable
            }
            do {
                return .found(try JSONDecoder().decode(PersistedState.self, from: data))
            } catch {
                return setAsideUnreadableLocked(data)
            }
        case errSecItemNotFound:
            return .empty
        default:
            Log.engine.error("keychain read failed: \(status, privacy: .public); stored state unavailable")
            return .unavailable
        }
    }

    func save(_ state: PersistedState) {
        lock.lock()
        defer { lock.unlock() }
        checkInstallLocked()
        guard installCheck != .wipeFailed else {
            Log.engine.error("group state not saved: the first-run clear failed in this launch")
            return
        }
        let data: Data
        do {
            data = try JSONEncoder().encode(state)
        } catch {
            Log.engine.error("group state could not be encoded")
            return
        }
        let status = storage.write(data, account: Self.account)
        if status != errSecSuccess {
            Log.engine.error("keychain write failed: \(status, privacy: .public)")
        }
    }

    private func checkInstallLocked() {
        guard installCheck == .pending else { return }
        let action = FirstRunAction.decide(
            flagPresent: defaults.object(forKey: installedKey) != nil,
            protectedDataAvailable: environment.isProtectedDataAvailable
        )
        switch action {
        case .keepStoredState:
            installCheck = .done
        case .waitForUnlock:
            installCheck = .skipped
            Log.engine.info("first-run check skipped: protected data unavailable")
        case .eraseStoredState:
            let status = storage.deleteAll()
            if FirstRunAction.eraseSucceeded(status) {
                defaults.set(true, forKey: installedKey)
                installCheck = .done
                Log.engine.info("first run after install: stored group state cleared")
            } else {
                installCheck = .wipeFailed
                Log.engine.error("first-run clear failed: \(status, privacy: .public); stored state ignored until the next launch")
            }
        }
    }

    private func setAsideUnreadableLocked(_ data: Data) -> GroupStoreLoad {
        let status = storage.write(data, account: Self.unreadableAccount)
        guard status == errSecSuccess else {
            Log.engine.error("stored group state is unreadable and could not be set aside: \(status, privacy: .public)")
            return .unavailable
        }
        Log.engine.error("stored group state is unreadable; kept a copy aside and starting empty")
        return .empty
    }
}
