import Foundation
import Testing
@testable import FriendFinderKit

/// Findings of the round-2 review of the engine.
@Suite struct EngineReviewFixTests {
    private func storedState(key: GroupKey, wasRunning: Bool) -> PersistedState {
        PersistedState(
            displayName: "Ioana",
            group: PersistedState.Group(key: key.rawValue, memberID: 42, inviterName: "Ana"),
            knownFriends: [],
            wasRunning: wasRunning
        )
    }

    @Test func eachTickRetriesTheStoreWhileItIsUnavailable() async throws {
        let h = EngineHarness()
        let key = GroupKey.generate()
        let store = InMemoryGroupStore(storedState(key: key, wasRunning: false), available: false)
        let node = h.makeNode("n", store: store)
        try await node.engine.start()
        #expect(node.engine.currentStatus().group == nil)
        h.ticks(2)
        #expect(store.loadCount == 4) // init, start() and two ticks
        #expect(!node.engine.currentDiagnostics().recentLog.contains { $0.contains("(tick)") })

        // The store becomes readable and no notification arrives: the next tick loads it.
        store.setAvailable(true)
        h.ticks(1)
        let status = node.engine.currentStatus()
        #expect(status.isRunning)
        #expect(status.group?.myID == FriendID(rawValue: 42))
        #expect(status.group?.tag == GroupCipher(key: key).tag)
        #expect(store.stored?.wasRunning == true)
        #expect(node.engine.currentDiagnostics().recentLog.contains { $0.hasSuffix("stored state loaded (tick)") })
        let loads = store.loadCount
        h.ticks(2)
        #expect(store.loadCount == loads)
    }

    @Test func aTimedShareShowsAsEndedWhileStopped() async throws {
        let h = EngineHarness()
        let (a, _) = try await h.makeGroupPair()
        a.engine.setSharing(true, until: h.clock.now().addingTimeInterval(60))
        a.engine.stop()
        h.advance(59)
        #expect(a.engine.currentStatus().isSharing)
        h.advance(61)
        let status = a.engine.currentStatus()
        #expect(status.isSharing == false)
        #expect(status.sharingResumesAt == nil)
    }

    @Test func aTimedPauseShowsAsEndedWhileStopped() async throws {
        let h = EngineHarness()
        let (a, _) = try await h.makeGroupPair()
        let resumesAt = h.clock.now().addingTimeInterval(30)
        a.engine.setSharing(false, until: resumesAt)
        a.engine.stop()
        #expect(a.engine.currentStatus().isSharing == false)
        #expect(a.engine.currentStatus().sharingResumesAt == resumesAt)
        h.advance(30)
        #expect(a.engine.currentStatus().isSharing)
        #expect(a.engine.currentStatus().sharingResumesAt == nil)
    }
}
