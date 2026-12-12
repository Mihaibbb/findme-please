import Foundation
import Security
import Testing
@testable import FriendFinderKit

/// A `KeychainItemStorage` in memory whose statuses a test can force.
private final class FakeKeychainItemStorage: KeychainItemStorage, @unchecked Sendable {
    private let lock = NSLock()
    private var items: [String: Data] = [:]
    private var forcedRead: OSStatus?
    private var forcedWrite: [String: OSStatus] = [:]
    private var forcedDelete: OSStatus?
    private var deletes = 0
    private var writes = 0

    init(items: [String: Data] = [:]) {
        self.items = items
    }

    func read(account: String) -> (status: OSStatus, data: Data?) {
        locked {
            if let forcedRead { return (forcedRead, nil) }
            guard let data = items[account] else { return (errSecItemNotFound, nil) }
            return (errSecSuccess, data)
        }
    }

    func write(_ data: Data, account: String) -> OSStatus {
        locked {
            writes += 1
            if let status = forcedWrite[account] { return status }
            items[account] = data
            return errSecSuccess
        }
    }

    func deleteAll() -> OSStatus {
        locked {
            deletes += 1
            if let forcedDelete { return forcedDelete }
            let status = items.isEmpty ? errSecItemNotFound : errSecSuccess
            items.removeAll()
            return status
        }
    }

    func forceRead(_ status: OSStatus?) { locked { forcedRead = status } }
    func forceWrite(_ status: OSStatus?, account: String) { locked { forcedWrite[account] = status } }
    func forceDelete(_ status: OSStatus?) { locked { forcedDelete = status } }
    func item(_ account: String) -> Data? { locked { items[account] } }
    var deleteCount: Int { locked { deletes } }
    var writeCount: Int { locked { writes } }

    private func locked<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }
}

/// A `UserDefaults` suite of its own, removed by `cleanUp()`.
private struct ScratchDefaults {
    let name = "FriendFinderKitTests.\(UUID().uuidString)"
    var defaults: UserDefaults { UserDefaults(suiteName: name)! }
    func cleanUp() { UserDefaults().removePersistentDomain(forName: name) }
}

@Suite struct KeychainGroupStoreTests {
    private let service = "app.findme.FriendFinderKit.tests"

    private var sample: PersistedState {
        PersistedState(
            displayName: "Ioana",
            group: PersistedState.Group(key: Data(0..<32), memberID: 42, inviterName: "Ana"),
            knownFriends: [PersistedState.KnownFriend(memberID: 7, name: "Bogdan")],
            wasRunning: true
        )
    }

    private func encoded(_ state: PersistedState) throws -> Data {
        try JSONEncoder().encode(state)
    }

    private func makeStore(
        _ storage: FakeKeychainItemStorage,
        defaults: UserDefaults,
        environment: FakeAppEnvironment = FakeAppEnvironment()
    ) -> KeychainGroupStore {
        KeychainGroupStore(service: service, environment: environment, defaults: defaults, storage: storage)
    }

    // MARK: Load outcomes

    @Test func loadTellsFoundEmptyAndUnavailableApart() throws {
        let scratch = ScratchDefaults()
        defer { scratch.cleanUp() }
        scratch.defaults.set(true, forKey: "\(service).installed")

        let storage = FakeKeychainItemStorage()
        let store = makeStore(storage, defaults: scratch.defaults)
        #expect(store.load() == .empty)

        store.save(sample)
        #expect(store.load() == .found(sample))

        storage.forceRead(errSecInteractionNotAllowed) // before the first unlock
        #expect(store.load() == .unavailable)
        storage.forceRead(errSecNotAvailable)
        #expect(store.load() == .unavailable)
        storage.forceRead(nil)
        #expect(store.load() == .found(sample))
        #expect(storage.deleteCount == 0)
    }

    @Test func undecodableStateIsSetAsideBeforeReportingEmpty() throws {
        let scratch = ScratchDefaults()
        defer { scratch.cleanUp() }
        scratch.defaults.set(true, forKey: "\(service).installed")
        let garbage = Data("not json".utf8)

        let storage = FakeKeychainItemStorage(items: [KeychainGroupStore.account: garbage])
        let store = makeStore(storage, defaults: scratch.defaults)
        #expect(store.load() == .empty)
        #expect(storage.item(KeychainGroupStore.unreadableAccount) == garbage)

        // When the copy cannot be written, the store reports unavailable instead.
        let stuck = FakeKeychainItemStorage(items: [KeychainGroupStore.account: garbage])
        stuck.forceWrite(errSecInteractionNotAllowed, account: KeychainGroupStore.unreadableAccount)
        #expect(makeStore(stuck, defaults: scratch.defaults).load() == .unavailable)
        #expect(stuck.item(KeychainGroupStore.account) == garbage)
    }

    @Test func blobWithMissingOrRenamedFieldsStillDecodes() throws {
        let old = Data(#"{"displayName":"Ioana","knownFriends":[],"isSharing":false,"sharingResumesAt":10,"wasRunning":true}"#.utf8)
        let state = try JSONDecoder().decode(PersistedState.self, from: old)
        #expect(state.isSharing == false)
        #expect(state.sharingFlipsAt == Date(timeIntervalSinceReferenceDate: 10))
        #expect(state.wasRunning)

        let sparse = try JSONDecoder().decode(PersistedState.self, from: Data(#"{"displayName":"Ioana"}"#.utf8))
        #expect(sparse == PersistedState(displayName: "Ioana"))
    }

    // MARK: First-run wipe

    @Test func firstRunWipesOnlyWithProtectedDataAndSetsTheFlagAfterwards() throws {
        let scratch = ScratchDefaults()
        defer { scratch.cleanUp() }
        let flag = "\(service).installed"
        let storage = FakeKeychainItemStorage(items: [KeychainGroupStore.account: try encoded(sample)])

        let store = makeStore(storage, defaults: scratch.defaults)
        #expect(store.load() == .empty)
        #expect(storage.deleteCount == 1)
        #expect(scratch.defaults.bool(forKey: flag))

        // The next launch keeps what this one saves.
        store.save(sample)
        let next = makeStore(storage, defaults: scratch.defaults)
        #expect(next.load() == .found(sample))
        #expect(storage.deleteCount == 1)
    }

    @Test func noWipeWhileProtectedDataIsUnavailable() throws {
        let scratch = ScratchDefaults()
        defer { scratch.cleanUp() }
        let flag = "\(service).installed"
        let storage = FakeKeychainItemStorage(items: [KeychainGroupStore.account: try encoded(sample)])
        let environment = FakeAppEnvironment()
        environment.setProtectedDataAvailable(false)

        // Before the first unlock: the flag reads as absent, the item cannot be read.
        storage.forceRead(errSecInteractionNotAllowed)
        let store = makeStore(storage, defaults: scratch.defaults, environment: environment)
        #expect(store.load() == .unavailable)
        #expect(storage.deleteCount == 0)
        #expect(scratch.defaults.object(forKey: flag) == nil)

        // Unlocked later in the same launch: still no wipe; the live group loads.
        storage.forceRead(nil)
        environment.makeProtectedDataAvailable()
        #expect(store.load() == .found(sample))
        #expect(storage.deleteCount == 0)
        #expect(scratch.defaults.object(forKey: flag) == nil)
    }

    @Test func failedWipeLeavesTheFlagUnsetAndTheStoreUnavailable() throws {
        let scratch = ScratchDefaults()
        defer { scratch.cleanUp() }
        let flag = "\(service).installed"
        let previous = try encoded(sample)
        let storage = FakeKeychainItemStorage(items: [KeychainGroupStore.account: previous])
        storage.forceDelete(errSecInteractionNotAllowed)

        let store = makeStore(storage, defaults: scratch.defaults)
        #expect(store.load() == .unavailable)
        #expect(scratch.defaults.object(forKey: flag) == nil)
        store.save(PersistedState(displayName: "Other"))
        #expect(storage.item(KeychainGroupStore.account) == previous)
        #expect(store.load() == .unavailable)
        #expect(storage.deleteCount == 1) // not retried in the same launch

        // The next launch tries again.
        storage.forceDelete(nil)
        let next = makeStore(storage, defaults: scratch.defaults)
        #expect(next.load() == .empty)
        #expect(storage.deleteCount == 2)
        #expect(scratch.defaults.bool(forKey: flag))
    }

    // MARK: System Keychain

    /// Add, then update, then read back, on the macOS Keychain under a service of its own.
    @Test func systemKeychainAddsUpdatesAndReads() throws {
        let scratch = ScratchDefaults()
        defer { scratch.cleanUp() }
        let service = "app.findme.FriendFinderKit.tests.\(UUID().uuidString)"
        let storage = SystemKeychainItemStorage(service: service)
        defer { _ = storage.deleteAll() }

        let store = KeychainGroupStore(service: service, environment: FakeAppEnvironment(), defaults: scratch.defaults)
        #expect(store.load() == .empty)
        store.save(sample) // add
        #expect(store.load() == .found(sample))
        var changed = sample
        changed.displayName = "Ioana Maria"
        store.save(changed) // update
        #expect(store.load() == .found(changed))
        #expect(storage.deleteAll() == errSecSuccess)
        #expect(store.load() == .empty)
    }
}
