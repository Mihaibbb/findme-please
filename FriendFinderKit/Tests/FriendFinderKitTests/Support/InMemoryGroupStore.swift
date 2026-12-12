import Foundation
@testable import FriendFinderKit

/// A `GroupStore` in memory. Thread-safe; `stored` shows what was last saved.
///
/// `setAvailable(false)` makes `load()` report `.unavailable`, as the Keychain does before
/// the first unlock. `save` always records the state and counts, so a test sees any save
/// the engine makes, even one it must not make.
final class InMemoryGroupStore: GroupStore, @unchecked Sendable {
    private let lock = NSLock()
    private var state: PersistedState?
    private var available: Bool
    private var saves = 0
    private var loads = 0

    init(_ state: PersistedState? = nil, available: Bool = true) {
        self.state = state
        self.available = available
    }

    func load() -> GroupStoreLoad {
        lock.lock()
        defer { lock.unlock() }
        loads += 1
        guard available else { return .unavailable }
        return state.map(GroupStoreLoad.found) ?? .empty
    }

    func save(_ state: PersistedState) {
        lock.lock()
        self.state = state
        saves += 1
        lock.unlock()
    }

    func setAvailable(_ value: Bool) {
        lock.lock()
        available = value
        lock.unlock()
    }

    var stored: PersistedState? {
        lock.lock()
        defer { lock.unlock() }
        return state
    }

    var saveCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return saves
    }

    var loadCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return loads
    }
}
