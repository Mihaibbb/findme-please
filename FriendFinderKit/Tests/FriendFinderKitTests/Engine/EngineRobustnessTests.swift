import Foundation
import Testing
@testable import FriendFinderKit

/// The positions `node` itself sent on `link` (relayed ones left out), opened with the group key.
private func sentPositions(_ node: EngineNode, on link: LinkID, key: GroupKey) -> [PositionPacket] {
    let cipher = GroupCipher(key: key)
    let own = node.engine.currentStatus().group?.myID
    return node.link.sentGroupFrames(on: link).compactMap { frame in
        if case .packet(.position(let position)) = PacketSealer.open(frame, cipher: cipher), position.memberID == own {
            return position
        }
        return nil
    }
}

private func sentProfiles(_ node: EngineNode, on link: LinkID) -> Int {
    node.link.sentGroupFrames(on: link).filter { $0.header.type == .profile }.count
}

/// A stored state for a phone that was running in a group, with one known friend.
private func storedRunningState(key: GroupKey = GroupKey.generate()) -> PersistedState {
    PersistedState(
        displayName: "Ioana",
        group: PersistedState.Group(key: key.rawValue, memberID: 42, inviterName: "Ana"),
        knownFriends: [PersistedState.KnownFriend(memberID: 7, name: "Ana")],
        wasRunning: true
    )
}

@Suite struct EngineStoreAvailabilityTests {
    // KS-LOCKED
    @Test func unavailableStoreIsNeverOverwritten() async throws {
        let h = EngineHarness()
        let stored = storedRunningState()
        let store = InMemoryGroupStore(stored, available: false)
        let node = h.makeNode("n", store: store)

        let status = node.engine.currentStatus()
        #expect(status.group == nil)
        #expect(status.isRunning == false)
        #expect(node.engine.currentFriends().isEmpty)

        node.engine.setDisplayName("Someone")
        node.engine.setSharing(false, until: nil)
        _ = node.engine.createGroup()
        try await node.engine.start() // retries the load: still unavailable
        h.ticks(1)
        node.engine.leaveGroup()
        node.engine.stop()

        #expect(store.saveCount == 0)
        #expect(store.stored == stored)
        #expect(store.loadCount == 3) // init, start() and the tick
        #expect(node.engine.currentDiagnostics().recentLog.contains { $0.contains("stored state unavailable") })
    }

    @Test func protectedDataSignalReloadsAndResumesAsInitWould() async throws {
        let h = EngineHarness()
        let key = GroupKey.generate()
        let store = InMemoryGroupStore(storedRunningState(key: key), available: false)
        let node = h.makeNode("n", store: store)
        #expect(node.engine.currentStatus().isRunning == false)
        #expect(node.location.startCount == 0)

        store.setAvailable(true)
        node.environment.makeProtectedDataAvailable()
        h.settle()

        let status = node.engine.currentStatus()
        #expect(status.isRunning)
        #expect(status.group?.myID == FriendID(rawValue: 42))
        #expect(status.group?.tag == GroupCipher(key: key).tag)
        #expect(status.displayName == "Ioana")
        #expect(node.engine.currentFriends().map(\.name) == ["Ana"])
        #expect(node.location.startCount == 1)
        #expect(node.location.requestAuthorizationCount == 0) // as after a relaunch: no prompt
        #expect(store.saveCount == 0)

        // It works: a group member hears it.
        let peer = h.makeNode("p")
        try peer.engine.join(GroupInvite(key: key, inviterName: "Ioana"))
        try await peer.engine.start()
        h.network.connect(node.link, peer.link)
        h.settle()
        #expect(peer.friend(FriendID(rawValue: 42))?.name == "Ioana")
    }

    @Test func startRetriesTheLoad() async throws {
        let h = EngineHarness()
        var state = storedRunningState()
        state.wasRunning = false
        let store = InMemoryGroupStore(state, available: false)
        let node = h.makeNode("n", store: store)
        #expect(node.engine.currentStatus().group == nil)

        store.setAvailable(true)
        try await node.engine.start()
        let status = node.engine.currentStatus()
        #expect(status.isRunning)
        #expect(status.group?.myID == FriendID(rawValue: 42))
        #expect(store.stored?.wasRunning == true)
        #expect(store.stored?.group == state.group)
    }

    @Test func storeFoundEmptyLaterKeepsWhatWasDoneMeanwhile() async throws {
        let h = EngineHarness()
        let store = InMemoryGroupStore(nil, available: false)
        let node = h.makeNode("n", store: store)
        node.engine.setDisplayName("Ioana")
        #expect(store.saveCount == 0)

        store.setAvailable(true)
        node.environment.send(.didBecomeActive)
        h.settle()
        #expect(store.stored?.displayName == "Ioana")
    }
}

@Suite struct EngineSendTriggerTests {
    // TICK-UPTIME
    @Test func fixAndFrameSendWhenTheTimerIsLate() async throws {
        // A Bluetooth send on every round, as for a moving phone (docs/DECISIONS.md 57):
        // this test is about when rounds run.
        let h = EngineHarness(configuration: .everyRoundOverBluetooth)
        let (a, b) = try await h.makeGroupPair()
        let key = try #require(a.engine.currentInvite()?.key)
        let link = try #require(a.link.linkIDs(to: b.link).first)
        let back = try #require(b.link.linkIDs(to: a.link).first)
        h.ticks(1)
        let aBefore = sentPositions(a, on: link, key: key).count
        let bBefore = sentPositions(b, on: back, key: key).count

        // The process was suspended: wall time moved 10 s, the timer did not run.
        h.clock.advance(by: 10)
        let fix = h.fix()
        h.emitFix(fix, on: a)
        h.settle()
        #expect(sentPositions(a, on: link, key: key).count == aBefore + 1)
        #expect(b.friend(a.memberID)?.updatedAt == fix.timestamp)
        // b accepted a's frame, and its own last send is old too: it sends.
        #expect(sentPositions(b, on: back, key: key).count == bBefore + 1)

        // More wakes within the interval send nothing more.
        h.emitFix(h.fix(), on: a)
        h.advance(2)
        h.emitFix(h.fix(), on: a)
        h.settle()
        #expect(sentPositions(a, on: link, key: key).count == aBefore + 1)
        // The timer restarted at the triggered send and fires one interval after it.
        h.advance(1)
        #expect(sentPositions(a, on: link, key: key).count == aBefore + 2)
    }

    @Test func triggersNeverSendMoreOftenThanTheInterval() async throws {
        // A Bluetooth send on every round, as for a moving phone (docs/DECISIONS.md 57):
        // this test is about when rounds run.
        let h = EngineHarness(configuration: .everyRoundOverBluetooth)
        let (a, b) = try await h.makeGroupPair()
        let key = try #require(a.engine.currentInvite()?.key)
        let link = try #require(a.link.linkIDs(to: b.link).first)
        let before = sentPositions(a, on: link, key: key).count

        // A fix every 0.25 s and b's traffic for 30 s: exactly one position per 3 s.
        for _ in 0..<120 {
            h.emitFix(h.fix(), on: a)
            h.advance(EngineHarness.step)
        }
        #expect(sentPositions(a, on: link, key: key).count - before == 10)
    }
}

@Suite struct EnginePositionContentTests {
    // REVOKED-STILL-SENT and NOFIX-ERASES
    @Test func revokedLocationSendsNoFixAndFriendsKeepTheLastCoordinate() async throws {
        let h = EngineHarness()
        let (a, b) = try await h.makeGroupPair()
        let key = try #require(a.engine.currentInvite()?.key)
        let link = try #require(a.link.linkIDs(to: b.link).first)
        let fix = h.fix()
        h.emitFix(fix, on: a)
        h.ticks(1)
        guard case .fix = sentPositions(a, on: link, key: key).last?.state else {
            Issue.record("expected a fix")
            return
        }

        a.location.emit(.authorization(.denied))
        h.fence()
        #expect(a.engine.currentSelf().coordinate == nil)
        h.ticks(1)
        #expect(sentPositions(a, on: link, key: key).last?.state == .noFix)

        // b keeps a's last coordinate with its own fix time.
        let seen = try #require(b.friend(a.memberID))
        #expect(seen.coordinate == fix.coordinate)
        #expect(seen.updatedAt == fix.timestamp)
        #expect(seen.isPaused == false)

        // A pause does hide it.
        a.location.emit(.authorization(.whenInUse))
        a.engine.setSharing(false, until: nil)
        h.settle()
        #expect(b.friend(a.memberID)?.coordinate == nil)
        #expect(b.friend(a.memberID)?.isPaused == true)
    }

    @Test func fixOlderThanSixtySecondsIsNotSent() async throws {
        let h = EngineHarness()
        let (a, b) = try await h.makeGroupPair()
        let key = try #require(a.engine.currentInvite()?.key)
        let link = try #require(a.link.linkIDs(to: b.link).first)
        h.emitFix(h.fix(), on: a)
        h.ticks(20) // the last send is 60 s after the fix
        guard case .fix = sentPositions(a, on: link, key: key).last?.state else {
            Issue.record("expected a fix")
            return
        }
        h.ticks(1)
        #expect(sentPositions(a, on: link, key: key).last?.state == .noFix)
    }
}

@Suite struct EngineGroupChangeTests {
    // GHOST
    @Test func rescanningTheCurrentGroupKeepsIdentityAndFriends() async throws {
        let h = EngineHarness()
        let (a, b) = try await h.makeGroupPair()
        h.ticks(1)
        let id = b.memberID
        let friends = b.engine.currentFriends()
        let saves = b.store.saveCount
        let invite = try #require(a.engine.currentInvite())

        try b.engine.join(GroupInvite(qrPayload: invite.qrPayload))
        #expect(b.memberID == id)
        #expect(b.engine.currentFriends() == friends)
        #expect(b.store.saveCount == saves)
        h.ticks(1)
        #expect(a.engine.currentFriends().count == 1)
    }

    @Test func silentFriendIsRemovedAfterAnHourAndForgotten() async throws {
        let h = EngineHarness()
        let (a, b) = try await h.makeGroupPair()
        h.ticks(1)
        #expect(b.store.stored?.knownFriends.count == 1)
        h.network.disconnect(a.link, b.link)
        h.settle()

        h.clock.advance(by: 3600 - 6)
        h.ticks(1)
        #expect(b.engine.currentFriends().count == 1) // 59 min 57 s
        h.ticks(2)
        #expect(b.engine.currentFriends().isEmpty)
        #expect(b.store.stored?.knownFriends.isEmpty == true)
    }

    @Test func restoredFriendsCountAsHeardAtLaunch() async throws {
        let h = EngineHarness()
        let store = InMemoryGroupStore(storedRunningState())
        let node = h.makeNode("n", store: store)
        #expect(node.engine.currentFriends().count == 1)
        h.clock.advance(by: 3600 - 3)
        h.ticks(1)
        #expect(node.engine.currentFriends().count == 1)
        h.ticks(1)
        #expect(node.engine.currentFriends().isEmpty)
        #expect(store.stored?.knownFriends.isEmpty == true)
    }

    // ADOPT-NO-PROFILE
    @Test func createGroupWhileRunningAnnouncesAtOnce() async throws {
        let h = EngineHarness()
        let (a, b) = try await h.makeGroupPair()
        h.ticks(1)
        let link = try #require(b.link.linkIDs(to: a.link).first)
        let profilesBefore = sentProfiles(b, on: link)
        let framesBefore = b.link.sentGroupFrames(on: link).count

        let invite = b.engine.createGroup()
        h.settle()
        let key = try #require(invite.key)
        #expect(sentPositions(b, on: link, key: key).count == 1)
        #expect(sentProfiles(b, on: link) == profilesBefore + 1)
        #expect(b.link.sentGroupFrames(on: link).count == framesBefore + 2)

        // a joins without any tick: b knows a's name and position at once.
        h.emitFix(h.fix(), on: a)
        try a.engine.join(invite)
        h.settle()
        #expect(h.scheduler.now == 3)
        let seen = try #require(b.friend(a.memberID))
        #expect(seen.name == "Ana")
        #expect(seen.coordinate != nil)
    }

    @Test func leavingWhileRunningSendsNothing() async throws {
        let h = EngineHarness()
        let (a, b) = try await h.makeGroupPair()
        let link = try #require(a.link.linkIDs(to: b.link).first)
        let before = a.link.sentGroupFrames(on: link).count
        a.engine.leaveGroup()
        h.settle()
        #expect(a.link.sentGroupFrames(on: link).count == before)
    }
}

@Suite struct EngineSharingAndStartTests {
    // SHARING-UNTIL
    @Test func timedShareEndsAtItsTime() async throws {
        let h = EngineHarness()
        let (a, b) = try await h.makeGroupPair()
        h.emitFix(h.fix(), on: a)
        let endsAt = h.clock.now().addingTimeInterval(30)
        a.engine.setSharing(true, until: endsAt)
        #expect(a.engine.currentStatus().isSharing)
        #expect(a.engine.currentStatus().sharingResumesAt == endsAt)
        #expect(a.store.stored?.sharingFlipsAt == endsAt)
        h.settle()
        #expect(b.friend(a.memberID)?.coordinate != nil)

        h.ticks(9) // 27 s: still sharing
        #expect(b.friend(a.memberID)?.isPaused == false)
        h.ticks(1) // 30 s: the flip happens before the position is built
        let paused = try #require(b.friend(a.memberID))
        #expect(paused.isPaused)
        #expect(paused.coordinate == nil)
        #expect(a.engine.currentStatus().isSharing == false)
        #expect(a.engine.currentStatus().sharingResumesAt == nil)
        #expect(a.store.stored?.isSharing == false)
        #expect(a.store.stored?.sharingFlipsAt == nil)
    }

    @Test func scheduledFlipSurvivesRelaunch() async throws {
        let h = EngineHarness()
        let (_, b) = try await h.makeGroupPair()
        let resumesAt = h.clock.now().addingTimeInterval(60)
        b.engine.setSharing(false, until: resumesAt)
        b.engine = nil
        h.rebuildEngine(b)
        #expect(b.engine.currentStatus().isSharing == false)
        #expect(b.engine.currentStatus().sharingResumesAt == resumesAt)
        h.ticks(20)
        #expect(b.engine.currentStatus().isSharing)
    }

    // START-CONTRACT
    @Test func startWhileRunningChecksPermissionsAndDoesNotThrow() async throws {
        let h = EngineHarness()
        let (a, _) = try await h.makeGroupPair()
        let requests = a.location.requestAuthorizationCount
        a.location.setAuthorization(.denied) // revoked in Settings; no event yet
        try await a.engine.start()
        let status = a.engine.currentStatus()
        #expect(status.isRunning)
        #expect(status.location == .denied)
        #expect(a.location.requestAuthorizationCount == requests + 1)

        a.link.setAvailability(.unauthorized)
        h.settle()
        try await a.engine.start()
        #expect(a.engine.currentStatus().bluetooth == .unauthorized)
        #expect(a.engine.currentStatus().isRunning)
    }

    /// The real link layer reports `.unknown` until its managers exist: a refusal shows up
    /// in status after `start()` returned.
    @Test func bluetoothRefusalLearnedAfterStartShowsInStatus() async throws {
        let h = EngineHarness()
        let node = h.makeNode("n")
        node.link.setAvailability(.unknown)
        h.settle()
        try await node.engine.start()
        h.settle()
        node.link.setAvailability(.unauthorized)
        h.settle()
        let status = node.engine.currentStatus()
        #expect(status.isRunning)
        #expect(status.bluetooth == .unauthorized)
    }
}

@Suite struct EngineConfigurationTests {
    // INTERVAL-ZERO
    @Test func intervalsAreClamped() {
        var requested = FriendFinderConfiguration()
        requested.bluetoothSendInterval = 0
        requested.internetSendInterval = -5
        requested.internetFetchInterval = 0.2
        requested.profileEveryNthPosition = 0
        var effective = FriendFinderEngine.effectiveConfiguration(requested)
        #expect(effective.bluetoothSendInterval == 0.5)
        #expect(effective.internetSendInterval == 1)
        #expect(effective.internetFetchInterval == 1)
        #expect(effective.profileEveryNthPosition == 1)

        requested.bluetoothSendInterval = .nan
        requested.internetSendInterval = .infinity
        requested.internetFetchInterval = 7
        effective = FriendFinderEngine.effectiveConfiguration(requested)
        #expect(effective.bluetoothSendInterval == 3)
        #expect(effective.internetSendInterval == 7)
        #expect(effective.internetFetchInterval == 7)
        #expect(FriendFinderEngine.effectiveConfiguration(FriendFinderConfiguration()) == FriendFinderConfiguration())
    }

    @Test func zeroIntervalSendsTwicePerSecond() async throws {
        var configuration = FriendFinderConfiguration()
        configuration.bluetoothSendInterval = 0
        // Clamped to one round, so a phone standing still sends on every round too.
        configuration.bluetoothStillSendInterval = 0
        let h = EngineHarness(configuration: configuration)
        let (a, b) = try await h.makeGroupPair()
        let link = try #require(a.link.linkIDs(to: b.link).first)
        let before = a.link.sentGroupFrames(on: link).filter { $0.header.type == .position }.count
        h.advance(3)
        let after = a.link.sentGroupFrames(on: link).filter { $0.header.type == .position }.count
        #expect(after - before == 6)
        #expect(a.engine.configuration.bluetoothSendInterval == 0.5)
    }
}

@Suite struct EngineTimerTests {
    /// `RepeatingTick` on the real dispatch scheduler: it repeats, and nothing runs after `cancel()`.
    @Test func repeatingTickRepeatsOnDispatchAndStopsOnCancel() {
        let queue = DispatchQueue(label: "FriendFinderKitTests.tick")
        let tick = RepeatingTick(scheduler: DispatchMeshScheduler(queue: queue))
        let fired = Counter()
        let enough = DispatchSemaphore(value: 0)
        tick.start(interval: 0.01) {
            if fired.increment() == 3 { enough.signal() }
        }
        #expect(enough.wait(timeout: .now() + 10) == .success)
        tick.cancel()
        let atCancel = fired.value
        // Work already scheduled on the serial queue runs before this marker, if at all.
        let marker = DispatchSemaphore(value: 0)
        queue.asyncAfter(deadline: .now() + 0.05) { marker.signal() }
        #expect(marker.wait(timeout: .now() + 10) == .success)
        #expect(fired.value <= atCancel + 1)
        let settled = fired.value
        let second = DispatchSemaphore(value: 0)
        queue.asyncAfter(deadline: .now() + 0.05) { second.signal() }
        #expect(second.wait(timeout: .now() + 10) == .success)
        #expect(fired.value == settled)
    }

    @Test func systemEnvironmentReportsProtectedDataOnMacOS() {
        #expect(SystemAppEnvironment().isProtectedDataAvailable)
    }
}

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    func increment() -> Int {
        lock.lock()
        defer { lock.unlock() }
        count += 1
        return count
    }

    var value: Int {
        lock.lock()
        defer { lock.unlock() }
        return count
    }
}
