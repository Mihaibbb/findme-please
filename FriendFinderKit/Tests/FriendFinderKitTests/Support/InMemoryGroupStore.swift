import Foundation
@testable import FriendFinderKit

/// A `GroupStore` in memory. Thread-safe; `stored` shows what was last saved.
final class InMemoryGroupStore: GroupStore, @unchecked Sendable {
    private let lock = NSLock()
    private var state: PersistedState?
    private var saves = 0

    init(_ state: PersistedState? = nil) {
        self.state = state
    }

    func load() -> PersistedState? {
        lock.lock()
        defer { lock.unlock() }
        return state
    }

    func save(_ state: PersistedState) {
        lock.lock()
        self.state = state
        saves += 1
        lock.unlock()
    }

    var stored: PersistedState? { load() }

    var saveCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return saves
    }
}
