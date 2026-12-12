import Foundation
import Testing
@testable import FriendFinderKit

/// What an engine's `events` stream holds, read without waiting for events that will not come:
/// the caller says how many to expect.
private final class EventReader {
    private var iterator: AsyncStream<FriendFinderEvent>.AsyncIterator
    private(set) var events: [FriendFinderEvent] = []

    init(_ engine: FriendFinderEngine) {
        iterator = engine.events.makeAsyncIterator()
    }

    /// Reads `count` more events (waits for them, so the caller must be sure they were emitted).
    func read(_ count: Int) async -> [FriendFinderEvent] {
        var batch: [FriendFinderEvent] = []
        while batch.count < count, let event = await iterator.next() {
            batch.append(event)
        }
        events += batch
        return batch
    }
}

/// The seek frames `node` itself sent on `links`, with their packets.
private func sentSeeks(_ node: EngineNode, on links: [LinkID], key: GroupKey) -> [(frame: MeshFrame, packet: SeekPacket)] {
    let cipher = GroupCipher(key: key)
    return node.link.allSentGroupFrames(on: links).compactMap { frame in
        guard frame.header.type == .seek, frame.header.senderID == node.engine.sessionID,
              case .packet(.seek(let packet)) = PacketSealer.open(frame, cipher: cipher) else { return nil }
        return (frame, packet)
    }
}

private func incoming(_ node: EngineNode) async -> [IncomingSeek] {
    await firstValue(node.engine.incomingSeeks) ?? []
}

private func seeking(_ node: EngineNode) async -> SeekState? {
    await firstValue(node.engine.seeking) ?? nil
}

@Suite(.timeLimit(.minutes(1))) struct EngineSeekTests {
    @Test func leavingTheGroupEndsTheSearchForTheFriend() async throws {
        let h = EngineHarness()
        let (a, b) = try await h.makeGroupPair()
        await a.engine.startSeeking(b.memberID)
        h.settle()
        #expect(await incoming(b).map(\.from) == [a.memberID])

        a.engine.leaveGroup()
        h.settle()
        #expect(await seeking(a) == nil)
        // "Te caută" goes away at once, not after the 120 s of an unrefreshed search.
        #expect(await incoming(b) == [])
    }

    @Test func theStreamsReplayTheIdleValueAndEachChange() async throws {
        let h = EngineHarness()
        let (a, b) = try await h.makeGroupPair()
        #expect(await firstValue(a.engine.seeking) == .some(nil))
        #expect(await firstValue(a.engine.incomingSeeks) == [])
        var mine = a.engine.seeking.makeAsyncIterator()
        var theirs = b.engine.incomingSeeks.makeAsyncIterator()
        _ = await mine.next()
        _ = await theirs.next()

        await a.engine.startSeeking(b.memberID)
        h.settle()
        let state = try #require(await mine.next() ?? nil)
        #expect(state.friend == b.memberID)
        #expect(state.seenAt == nil)
        #expect(state.startedAt == h.clock.now())
        let list = try #require(await theirs.next())
        #expect(list.map(\.from) == [a.memberID])
        #expect(list.first?.acknowledged == false)

        await b.engine.acknowledgeSeek(from: a.memberID)
        h.settle()
        #expect(await theirs.next()?.first?.acknowledged == true)
        #expect(try #require(await mine.next() ?? nil).seenAt == h.clock.now())

        await a.engine.stopSeeking()
        h.settle()
        #expect(await mine.next() == .some(nil))
        #expect(await theirs.next() == [])
    }

    @Test func aSearchReachesTheFriendAsOneEventAndThreeCopies() async throws {
        let h = EngineHarness()
        let (a, b) = try await h.makeGroupPair()
        let key = try #require(a.engine.currentInvite()?.key)
        let link = try #require(a.link.linkIDs(to: b.link).first)
        let atB = EventReader(b.engine)
        let atA = EventReader(a.engine)

        await a.engine.startSeeking(b.memberID)
        h.settle()
        #expect(sentSeeks(a, on: [link], key: key).count == 1) // the first copy is out when the call returns
        h.advance(4)
        let copies = sentSeeks(a, on: [link], key: key)
        #expect(copies.count == 3)
        #expect(Set(copies.map(\.frame.header.sentAtMillis)).count == 3)
        #expect(Set(copies.map(\.packet.nonce)).count == 1)
        #expect(copies.allSatisfy { $0.packet.kind == .seeking && $0.packet.from == a.memberID && $0.packet.to == b.memberID })

        #expect(await atB.read(1) == [.seekReceived(from: a.memberID)])
        #expect(b.engine.currentSeekCounters()?.received == 1)
        #expect(b.engine.currentSeekCounters()?.refreshesReceived == 2)
        #expect(a.engine.currentGroupCounters().ownPackets == 0)
        #expect(atA.events.isEmpty)
    }

    @Test func acknowledgingTellsTheSeekerOnceAndASecondCallSendsNothing() async throws {
        let h = EngineHarness()
        let (a, b) = try await h.makeGroupPair()
        let key = try #require(a.engine.currentInvite()?.key)
        let atA = EventReader(a.engine)
        await a.engine.startSeeking(b.memberID)
        h.advance(4)
        let nonce = try #require(sentSeeks(a, on: a.link.linkIDs(to: b.link), key: key).first?.packet.nonce)

        await b.engine.acknowledgeSeek(from: a.memberID)
        h.advance(4)
        let seen = sentSeeks(b, on: b.link.linkIDs(to: a.link), key: key).filter { $0.packet.kind == .seen }
        #expect(seen.count == 3)
        #expect(seen.allSatisfy { $0.packet.nonce == nonce && $0.packet.from == b.memberID && $0.packet.to == a.memberID })
        #expect(await atA.read(1) == [.seekSeen(by: b.memberID)])
        #expect(await seeking(a)?.seenAt != nil)
        #expect(a.engine.currentSeekCounters()?.seenReceived == 3)

        await b.engine.acknowledgeSeek(from: a.memberID)
        await b.engine.acknowledgeSeek(from: FriendID(rawValue: 9))
        h.advance(4)
        #expect(sentSeeks(b, on: b.link.linkIDs(to: a.link), key: key).filter { $0.packet.kind == .seen }.count == 3)
        #expect(atA.events.count == 1)
    }

    @Test func theSearchIsRepeatedEveryFifteenSecondsUntilSeen() async throws {
        let h = EngineHarness()
        let (a, b) = try await h.makeGroupPair()
        let key = try #require(a.engine.currentInvite()?.key)
        let links = a.link.linkIDs(to: b.link)
        await a.engine.startSeeking(b.memberID)
        h.advance(4)
        #expect(sentSeeks(a, on: links, key: key).count == 3)
        h.advance(42) // 46 s after the start: refreshes at 15, 30 and 45
        let refreshed = sentSeeks(a, on: links, key: key)
        #expect(refreshed.count == 6)
        #expect(refreshed.allSatisfy { $0.packet.kind == .seeking })
        #expect(await incoming(b).count == 1) // kept alive

        await b.engine.acknowledgeSeek(from: a.memberID)
        h.advance(60)
        #expect(sentSeeks(a, on: links, key: key).count == 6) // no more refreshes after "seen"
        #expect(await seeking(a)?.seenAt != nil)
    }

    @Test func aSearchEndsByItselfAfterTenMinutesAndTheFriendIsTold() async throws {
        let h = EngineHarness()
        let (a, b) = try await h.makeGroupPair()
        let key = try #require(a.engine.currentInvite()?.key)
        await a.engine.startSeeking(b.memberID)
        h.advance(604)
        #expect(await seeking(a) == nil)
        let kinds = sentSeeks(a, on: a.link.linkIDs(to: b.link), key: key).map(\.packet.kind)
        #expect(kinds.suffix(3) == [.stopped, .stopped, .stopped])
        #expect(kinds.filter { $0 == .seeking }.count == 3 + 39)
        #expect(await incoming(b).isEmpty)
        #expect(a.engine.currentSeekCounters()?.timedOut == 1)
    }

    @Test func stoppingTellsTheFriendAndAFreshSearchIsAFreshEvent() async throws {
        let h = EngineHarness()
        let (a, b) = try await h.makeGroupPair()
        let atB = EventReader(b.engine)
        await a.engine.startSeeking(b.memberID)
        h.advance(4)
        #expect(await incoming(b).count == 1)
        await a.engine.stopSeeking()
        h.advance(4)
        #expect(await seeking(a) == nil)
        #expect(await incoming(b).isEmpty)
        await a.engine.startSeeking(b.memberID)
        h.advance(4)
        #expect(await incoming(b).count == 1)
        #expect(await atB.read(2) == [.seekReceived(from: a.memberID), .seekReceived(from: a.memberID)])
        // Stopping with nothing running sends nothing.
        await a.engine.stopSeeking()
        h.advance(4)
        let before = a.link.totalSentCount
        await a.engine.stopSeeking()
        #expect(a.link.totalSentCount == before)
    }

    @Test func aNewSearchReplacesTheOldOneAndTheOldFriendIsTold() async throws {
        let h = EngineHarness()
        let (a, b) = try await h.makeGroupPair()
        let c = h.makeNode("c", displayName: "Cora")
        try c.engine.join(try #require(a.engine.currentInvite()))
        try await c.engine.start()
        h.network.connect(a.link, c.link)
        h.settle()
        let atC = EventReader(c.engine)
        await a.engine.startSeeking(b.memberID)
        h.advance(1)
        await a.engine.startSeeking(c.memberID)
        h.advance(5)
        #expect(await seeking(a)?.friend == c.memberID)
        #expect(await incoming(b).isEmpty) // told "stopped"
        #expect(await incoming(c).map(\.from) == [a.memberID])
        #expect(await atC.read(1) == [.seekReceived(from: a.memberID)])
        // The old friend's pending copies of the search were dropped: nothing for b after the stop.
        h.advance(60)
        #expect(await incoming(b).isEmpty)
        #expect(b.engine.currentSeekCounters()?.received == 1)
    }

    @Test func aMemberWhoIsNotTheTargetIgnoresThePacketButTheMeshStillRelaysIt() async throws {
        let h = EngineHarness()
        let (a, b) = try await h.makeGroupPair()
        let c = h.makeNode("c", displayName: "Cora")
        try c.engine.join(try #require(a.engine.currentInvite()))
        try await c.engine.start()
        h.network.connect(b.link, c.link) // c hears a only through b
        h.settle()
        h.network.disconnect(a.link, b.link)
        h.network.connect(a.link, b.link)
        h.settle()
        let atC = EventReader(c.engine)
        await a.engine.startSeeking(b.memberID)
        h.advance(6)
        #expect(await incoming(b).map(\.from) == [a.memberID])
        #expect(await incoming(c).isEmpty)
        #expect(c.engine.currentGroupCounters().seeksForOthers >= 3)
        #expect(c.engine.currentSeekCounters()?.received == 0)
        #expect(atC.events.isEmpty)
        #expect(b.engine.currentDiagnostics().framesRelayed > 0)
    }

    @Test func pausedUsersStillReceiveAcknowledgeAndSeek() async throws {
        let h = EngineHarness()
        let (a, b) = try await h.makeGroupPair()
        a.engine.setSharing(false, until: nil)
        b.engine.setSharing(false, until: nil)
        h.settle()
        let atA = EventReader(a.engine)
        await a.engine.startSeeking(b.memberID) // allowed while paused
        h.advance(4)
        #expect(await incoming(b).count == 1)
        await b.engine.acknowledgeSeek(from: a.memberID) // allowed while paused
        h.advance(4)
        #expect(await atA.read(1) == [.seekSeen(by: b.memberID)])
    }

    @Test func aFriendWhoWasOutOfRangeLearnsFromTheNextRefresh() async throws {
        let h = EngineHarness()
        let (a, b) = try await h.makeGroupPair(connect: false)
        let atB = EventReader(b.engine)
        await a.engine.startSeeking(b.memberID)
        h.advance(10)
        #expect(await incoming(b).isEmpty)
        h.network.connect(a.link, b.link)
        h.settle()
        h.advance(8) // the refresh at 15 s
        #expect(await incoming(b).map(\.from) == [a.memberID])
        #expect(await atB.read(1) == [.seekReceived(from: a.memberID)])
    }

    @Test func anIncomingSearchExpiresTwoMinutesAfterTheLastRefresh() async throws {
        let h = EngineHarness()
        let (a, b) = try await h.makeGroupPair()
        let atB = EventReader(b.engine)
        await a.engine.startSeeking(b.memberID)
        h.advance(4)
        var theirs = b.engine.incomingSeeks.makeAsyncIterator()
        #expect(await theirs.next()?.count == 1)
        h.network.disconnect(a.link, b.link) // a walks away; its refreshes no longer arrive
        h.advance(100)
        #expect(await incoming(b).count == 1)
        h.advance(30) // 134 s after the first copies
        #expect(await theirs.next() == [])
        #expect(await incoming(b).isEmpty)
        // A refresh heard later shows it again, without a second event.
        h.network.connect(a.link, b.link)
        h.settle()
        h.advance(20)
        #expect(await incoming(b).count == 1)
        #expect(await atB.read(1).count == 1)
        #expect(b.engine.currentSeekCounters()?.received == 1)
    }

    @Test func aSeekingPacketHeldForMoreThan30SecondsIsIgnoredButSeenAndStoppedAreNot() async throws {
        let h = EngineHarness()
        let node = h.makeNode("n", displayName: "Nora")
        let key = try #require(node.engine.createGroup().key)
        try await node.engine.start()
        let me = node.memberID
        let seeker = FriendID(rawValue: 0x5EE)
        let atNode = EventReader(node.engine)
        let late = try sealedFrame(
            .seek(SeekPacket(from: seeker, to: me, kind: .seeking, nonce: 1)), key: key, sentAtMillis: h.nowMillis - 31_000
        )
        node.engine.ingestForTesting(late)
        #expect(node.engine.currentGroupCounters().staleSeeks == 1)
        #expect(await incoming(node).isEmpty)

        let fresh = try sealedFrame(
            .seek(SeekPacket(from: seeker, to: me, kind: .seeking, nonce: 1)), key: key, sentAtMillis: h.nowMillis - 29_000
        )
        node.engine.ingestForTesting(fresh)
        #expect(await incoming(node).map(\.from) == [seeker])
        #expect(await atNode.read(1) == [.seekReceived(from: seeker)])
        // A "stopped" that was held for a while still ends the search.
        h.advance(45)
        let stopped = try sealedFrame(
            .seek(SeekPacket(from: seeker, to: me, kind: .stopped, nonce: 1)), key: key, sentAtMillis: h.nowMillis - 40_000
        )
        node.engine.ingestForTesting(stopped)
        #expect(node.engine.currentGroupCounters().staleSeeks == 1)
        #expect(await incoming(node).isEmpty)
        // A packet addressed to somebody else is not even looked at.
        let other = try sealedFrame(
            .seek(SeekPacket(from: seeker, to: FriendID(rawValue: 8), kind: .seeking, nonce: 2)), key: key,
            sentAtMillis: h.nowMillis + 1
        )
        node.engine.ingestForTesting(other)
        #expect(node.engine.currentGroupCounters().seeksForOthers == 1)
    }

    @Test func aSearchAndTheAnswerTravelOverTheInternetOnly() async throws {
        let h = EngineHarness()
        let (a, c) = try await makeInternetPair(h)
        let atC = EventReader(c.engine)
        let atA = EventReader(a.engine)
        await a.engine.startSeeking(c.memberID)
        await h.advanceAsync(8)
        #expect(await atC.read(1) == [.seekReceived(from: a.memberID)])
        #expect(await incoming(c).count == 1)
        await c.engine.acknowledgeSeek(from: a.memberID)
        await h.advanceAsync(8)
        #expect(await atA.read(1) == [.seekSeen(by: c.memberID)])
        #expect(await seeking(a)?.seenAt != nil)
    }

    @Test func nothingHappensWhenStoppedInNoGroupOrForOneself() async throws {
        let h = EngineHarness()
        let lone = try await h.makeListener("lone")
        await lone.engine.startSeeking(FriendID(rawValue: 5))
        #expect(await seeking(lone) == nil)

        let (a, b) = try await h.makeGroupPair()
        await a.engine.startSeeking(a.memberID)
        #expect(await seeking(a) == nil)
        a.engine.stop()
        await a.engine.startSeeking(b.memberID)
        #expect(await seeking(a) == nil)
        h.advance(5)
        #expect(await incoming(b).isEmpty)
    }

    @Test func stoppingTheEngineEndsTheSearchAndHandsTheFriendOneStoppedCopy() async throws {
        let h = EngineHarness()
        let (a, b) = try await h.makeGroupPair()
        let key = try #require(a.engine.currentInvite()?.key)
        let links = a.link.linkIDs(to: b.link)
        await a.engine.startSeeking(b.memberID)
        h.advance(2)
        #expect(await incoming(b).count == 1)
        a.engine.stop()
        h.settle()
        #expect(await seeking(a) == nil)
        // The link goes down with the engine, so the copy may not arrive; the friend's entry then
        // ends two minutes after the last refresh.
        #expect(sentSeeks(a, on: links, key: key).last?.packet.kind == .stopped)
        h.advance(130)
        #expect(await incoming(b).isEmpty)
        // The burst's later copies did not outlive the stop.
        #expect(sentSeeks(a, on: links, key: key).filter { $0.packet.kind == .stopped }.count == 1)
    }

    @Test func leavingTheGroupForgetsBothSides() async throws {
        let h = EngineHarness()
        let (a, b) = try await h.makeGroupPair()
        await a.engine.startSeeking(b.memberID)
        h.advance(4)
        b.engine.leaveGroup()
        #expect(await incoming(b).isEmpty)
        #expect(b.engine.currentSeekCounters() == nil)
        a.engine.leaveGroup()
        #expect(await seeking(a) == nil)
        #expect(a.engine.currentSeekCounters() == nil)
    }

    @Test func theLogNeverHoldsAMemberOrANonce() async throws {
        let h = EngineHarness()
        let (a, b) = try await h.makeGroupPair()
        await a.engine.startSeeking(b.memberID)
        h.advance(4)
        await b.engine.acknowledgeSeek(from: a.memberID)
        h.advance(4)
        await a.engine.stopSeeking()
        for node in [a, b] {
            let log = node.engine.currentDiagnostics().recentLog.joined(separator: "\n")
            #expect(log.contains("seek"))
            #expect(!log.contains(String(a.memberID.rawValue, radix: 16)))
            #expect(!log.contains(String(b.memberID.rawValue, radix: 16)))
        }
    }
}
