import Foundation
import Testing
@testable import FriendFinderKit

/// Findings of the round-3 review of the engine (m2m3-engine).
@Suite(.timeLimit(.minutes(1))) struct EngineRound3FixTests {
    // MARK: A timed share or pause flips on the status stream while stopped

    @Test(arguments: [true, false])
    func aTimedShareOrPauseFlipsOnTheStatusStreamWhileStopped(sharing: Bool) async throws {
        let h = EngineHarness()
        let (a, _) = try await h.makeGroupPair()
        let flipsAt = h.clock.now().addingTimeInterval(60)
        a.engine.setSharing(sharing, until: flipsAt)
        a.engine.stop()

        h.advance(59)
        var early = a.engine.status.makeAsyncIterator()
        let before = try #require(await early.next())
        #expect(before.isSharing == sharing)
        #expect(before.sharingResumesAt == flipsAt)

        h.advance(2)
        // The stream replays the latest value it published: the flip must have been published.
        var late = a.engine.status.makeAsyncIterator()
        let after = try #require(await late.next())
        #expect(after.isRunning == false)
        #expect(after.isSharing == !sharing)
        #expect(after.sharingResumesAt == nil)
        #expect(a.store.stored?.isSharing == !sharing)
        #expect(a.store.stored?.sharingFlipsAt == nil)
    }

    @Test func startingAgainHandsTheFlipBackToTheTick() async throws {
        let h = EngineHarness()
        let (a, _) = try await h.makeGroupPair()
        a.engine.setSharing(false, until: h.clock.now().addingTimeInterval(30))
        a.engine.stop()
        h.advance(10)
        try await a.engine.start()
        h.settle()
        h.advance(21)
        #expect(a.engine.currentStatus().isSharing)
        #expect(a.engine.currentDiagnostics().recentLog.filter { $0.hasSuffix("sharing resumed (pause ended)") }.count == 1)
    }

    // MARK: The cadence counts only what the courier took

    @Test func publishOwnSaysWhetherTheCourierTookTheFrame() async {
        let world = CourierWorld()
        let a = await world.node("a")
        #expect(a.courier.publishOwn(CourierFixture.frame(.hello, sentAt: world.now)) == false)
        a.client.isOffline = true
        for seed in UInt8(1)...3 {
            #expect(a.courier.publishOwn(CourierFixture.frame(.position, sentAt: world.now, seed: seed)))
            await a.courier.waitUntilIdle()
        }
        #expect(a.status.reachability == .unreachable)
        // One attempt per 10 s while unreachable.
        #expect(a.courier.publishOwn(CourierFixture.frame(.position, sentAt: world.now, seed: 4)) == false)
        await world.advance(10)
        #expect(a.courier.publishOwn(CourierFixture.frame(.position, sentAt: world.now, seed: 5)))
        await a.courier.waitUntilIdle()
        a.courier.stop()
        #expect(a.courier.publishOwn(CourierFixture.frame(.position, sentAt: world.now, seed: 6)) == false)
    }

    @Test func aPauseTheCourierRefusedIsOfferedAgainWithoutWaitingForTheInterval() async throws {
        let h = EngineHarness()
        let a = h.makeNode("a", displayName: "Ana", internet: true)
        let key = try #require(a.engine.createGroup().key)
        let client = try #require(a.internet)
        client.isOffline = true
        try await a.engine.start()
        h.emitFix(h.fix(), on: a)
        var waited: TimeInterval = 0
        while a.engine.currentInternetStatus()?.reachability != .unreachable {
            await h.advanceAsync(0.25)
            waited += 0.25
            try #require(waited < 60)
        }
        #expect(storedPositions(h, client: "a", key: key).isEmpty)

        // The courier has just become unreachable: its next own attempt is 10 s away, so it
        // refuses the paused position. The internet comes back meanwhile.
        client.isOffline = false
        let droppedBefore = try #require(a.engine.currentInternetStatus()).counters.dropped
        let pausedAt = h.clock.now()
        a.engine.setSharing(false, until: nil)
        await h.settleAsync()
        #expect(try #require(a.engine.currentInternetStatus()).counters.dropped >= droppedBefore + 1)

        // Friends on the internet learn about the pause at the courier's next attempt, 10 s after
        // it became unreachable: the refused pause was never recorded as published.
        await h.advanceAsync(12)
        let paused = storedPositions(h, client: "a", key: key).filter { $0.position.state == .paused }
        let first = try #require(paused.first)
        #expect(first.sentAt.timeIntervalSince(pausedAt) < 12)
    }

    // MARK: A move reaches the internet when the fix arrives

    @Test func aMoveOfTwentyMetresReachesTheInternetWhenTheFixArrives() async throws {
        let h = EngineHarness()
        let a = h.makeNode("a", displayName: "Ana", internet: true)
        let key = try #require(a.engine.createGroup().key)
        let listener = try await h.makeListener("l")
        try await a.engine.start()
        h.network.connect(a.link, listener.link)
        let base = h.fix()
        h.emitFix(base, on: a)
        await h.settleAsync()
        await h.advanceAsync(4)
        let published = storedPositions(h, client: "a", key: key).count
        #expect(published >= 1)
        let link = try #require(a.link.linkIDs(to: listener.link).first)
        let bluetoothPositions = a.link.sentGroupFrames(on: link).filter { $0.header.type == .position }.count

        // The last Bluetooth send was about a second ago: none is due now.
        h.emitFix(h.fix(latitude: base.coordinate.latitude, longitude: base.coordinate.longitude), on: a)
        await h.settleAsync()
        #expect(storedPositions(h, client: "a", key: key).count == published)

        let moved = h.fix(latitude: base.coordinate.latitude + 21.0 / 111_195.0, longitude: base.coordinate.longitude)
        h.emitFix(moved, on: a)
        await h.settleAsync()
        let after = storedPositions(h, client: "a", key: key)
        #expect(after.count == published + 1)
        let last = try #require(after.last)
        #expect(abs(last.sentAt.timeIntervalSince(h.clock.now())) < 0.01)
        guard case .fix(let fix) = last.position.state else {
            Issue.record("the moved position carries no fix")
            return
        }
        #expect(abs(fix.coordinate.latitude - moved.coordinate.latitude) < 1e-6)
        // Bluetooth keeps its own cadence.
        #expect(a.link.sentGroupFrames(on: link).filter { $0.header.type == .position }.count == bluetoothPositions)
    }

    // MARK: internetReachable after stop

    @Test func internetReachableReadsFalseAfterStop() async throws {
        let h = EngineHarness()
        let (a, _) = try await makeInternetPair(h)
        h.emitFix(h.fix(), on: a)
        await h.advanceAsync(6)
        #expect(a.engine.currentStatus().internetReachable)

        a.engine.stop()
        await h.settleAsync()
        #expect(a.engine.currentStatus().internetReachable == false)
        var stream = a.engine.status.makeAsyncIterator()
        #expect(await stream.next()?.internetReachable == false)

        try await a.engine.start()
        await h.advanceAsync(6)
        #expect(a.engine.currentStatus().internetReachable)
    }
}
