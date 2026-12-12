// Adapted from Bitchat (Unlicense): bitchatTests/Services/BLEScheduledRelayStoreTests.swift @ 669d5ea
//
// `DispatchWorkItem` replaced by a test `MeshScheduledWork`; the store is generic, tested with `String` keys.

import Foundation
import Testing
@testable import FriendFinderKit

private final class TestWork: MeshScheduledWork, @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    func cancel() {
        lock.lock()
        cancelled = true
        lock.unlock()
    }
}

@Suite("Scheduled relay store tests")
struct ScheduledRelayStoreTests {
    @Test("schedule tracks relay count and remove returns work item")
    func scheduleAndRemove() {
        var store = ScheduledRelayStore<String>()
        let first = TestWork()
        let second = TestWork()

        store.schedule(first, messageID: "one")
        store.schedule(second, messageID: "two")

        #expect(store.count == 2)
        #expect(!store.isEmpty)
        let removed = store.remove(messageID: "one")
        #expect(removed.map { $0 === first } == true)
        #expect(store.count == 1)
        let missing = store.remove(messageID: "missing")
        #expect(missing == nil)
    }

    @Test("cancel removes and cancels a scheduled relay")
    func cancelScheduledRelay() {
        var store = ScheduledRelayStore<String>()
        let workItem = TestWork()

        store.schedule(workItem, messageID: "relay")

        let didCancel = store.cancel(messageID: "relay")
        #expect(didCancel)
        #expect(workItem.isCancelled)
        #expect(store.isEmpty)
        let didCancelAgain = store.cancel(messageID: "relay")
        #expect(!didCancelAgain)
    }

    @Test("cancel all cancels every scheduled relay")
    func cancelAllScheduledRelays() {
        var store = ScheduledRelayStore<String>()
        let first = TestWork()
        let second = TestWork()

        store.schedule(first, messageID: "first")
        store.schedule(second, messageID: "second")
        store.cancelAll()

        #expect(first.isCancelled)
        #expect(second.isCancelled)
        #expect(store.isEmpty)
    }

    @Test("capacity guard only removes when over limit")
    func capacityGuardRemovesOnlyWhenOverLimit() {
        var store = ScheduledRelayStore<String>()

        let first = TestWork()
        let second = TestWork()
        let third = TestWork()

        store.schedule(first, messageID: "one")
        store.schedule(second, messageID: "two")
        store.removeAllIfOverCapacity(2)
        #expect(store.count == 2)
        #expect(!first.isCancelled)
        #expect(!second.isCancelled)

        store.schedule(third, messageID: "three")
        store.removeAllIfOverCapacity(2)
        #expect(store.isEmpty)
        #expect(first.isCancelled)
        #expect(second.isCancelled)
        #expect(third.isCancelled)
    }
}
