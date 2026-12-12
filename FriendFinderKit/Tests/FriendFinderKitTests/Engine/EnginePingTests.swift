import Foundation
import Testing
@testable import FriendFinderKit

/// Reads one engine's `events` stream. The stream buffers what was emitted, and
/// `GroupCounters.pingEvents` says how many were, so reading never waits for an event
/// that will not come.
final class PingEventReader {
    private let engine: FriendFinderEngine
    private var iterator: AsyncStream<FriendFinderEvent>.AsyncIterator
    private(set) var events: [FriendFinderEvent] = []

    init(_ engine: FriendFinderEngine) {
        self.engine = engine
        iterator = engine.events.makeAsyncIterator()
    }

    /// Every event emitted so far, in order.
    func read() async -> [FriendFinderEvent] {
        let emitted = engine.currentGroupCounters().pingEvents
        while events.count < emitted, let event = await iterator.next() {
            events.append(event)
        }
        return events
    }
}

private func sender(_ event: FriendFinderEvent) -> FriendID {
    switch event {
    case .pingReceived(let from, _, _): return from
    case .announcementReceived, .seekReceived, .seekSeen: preconditionFailure("not a ping")
    }
}

/// The ping frames `node` itself sent on its links to `other`, the closed ones included.
private func sentPings(_ node: EngineNode, on links: [LinkID]) -> [MeshFrame] {
    node.link.allSentGroupFrames(on: links).filter {
        $0.header.type == .ping && $0.header.senderID == node.engine.sessionID
    }
}

@Suite(.timeLimit(.minutes(1))) struct EnginePingTests {
    @Test func onePingIsOneEventAtTheFriendAndNoneAtAnotherMember() async throws {
        let h = EngineHarness()
        let (a, b) = try await h.makeGroupPair()
        let c = h.makeNode("c", displayName: "Cora")
        try c.engine.join(try #require(a.engine.currentInvite()))
        try await c.engine.start()
        h.network.connect(a.link, c.link)
        h.settle()
        let atB = PingEventReader(b.engine)
        let atC = PingEventReader(c.engine)
        let link = try #require(a.link.linkIDs(to: b.link).first)
        let pingedAt = h.clock.now()

        await a.engine.ping(b.memberID)
        h.settle()
        #expect(sentPings(a, on: [link]).count == 1) // the first copy is out when ping returns
        h.advance(5)
        #expect(sentPings(a, on: [link]).count == 3)
        let events = await atB.read()
        #expect(events == [.pingReceived(from: a.memberID, name: "Ana", at: pingedAt)])
        #expect(await atC.read().isEmpty)
        #expect(c.engine.currentGroupCounters().pingsForOthers >= 3)

        // A second call 11 s after the first is a second event.
        h.advance(6)
        await a.engine.ping(b.memberID)
        h.advance(5)
        let later = await atB.read()
        #expect(later.count == 2)
        #expect(later.last.map(sender) == a.memberID)
        #expect(await atC.read().isEmpty)

        let sentLog = a.engine.currentDiagnostics().recentLog.filter { $0.hasSuffix(" ping sent") }
        let receivedLog = b.engine.currentDiagnostics().recentLog.filter { $0.hasSuffix(" ping received") }
        #expect(sentLog.count == 2)
        #expect(receivedLog.count == 2)
    }

    @Test func aPingReachesAFriendWithNoLinkOverTheInternet() async throws {
        let h = EngineHarness()
        let (a, c) = try await makeInternetPair(h)
        let key = try #require(a.engine.currentInvite()?.key)
        let atC = PingEventReader(c.engine)
        await a.engine.ping(c.memberID)
        await h.settleAsync()
        await h.advanceAsync(6)

        let events = await atC.read()
        #expect(events.count == 1)
        #expect(events.first.map(sender) == a.memberID)
        let pings = storedPackets(h, client: "a", key: key).filter { $0.frame.header.type == .ping }
        #expect(pings.count == 3)
        #expect(Set(pings.map(\.frame.header.sentAtMillis)).count == 3)
    }

    @Test func aPingReachesAFriendThroughABridgeOfAnotherGroup() async throws {
        let h = EngineHarness()
        let a = h.makeNode("a", displayName: "Ana")
        let b = h.makeNode("b", displayName: "Bogdan", internet: true)
        let c = h.makeNode("c", displayName: "Cora", internet: true)
        let invite = a.engine.createGroup()
        try c.engine.join(GroupInvite(qrPayload: invite.qrPayload))
        _ = b.engine.createGroup()
        for node in [a, b, c] {
            try await node.engine.start()
        }
        h.network.connect(a.link, b.link)
        await h.settleAsync()
        await h.advanceAsync(6) // c learns a's name through the bridge
        let atC = PingEventReader(c.engine)

        await a.engine.ping(c.memberID)
        await h.advanceAsync(6)
        let events = await atC.read()
        #expect(events.count == 1)
        if case .pingReceived(let from, let name, _)? = events.first {
            #expect(from == a.memberID)
            #expect(name == "Ana")
        }
        #expect(c.friend(a.memberID)?.source == .bridge)
    }

    @Test func aPingSentWhilePausedStillArrives() async throws {
        let h = EngineHarness()
        let (a, b) = try await h.makeGroupPair()
        a.engine.setSharing(false, until: nil)
        h.settle()
        let atB = PingEventReader(b.engine)
        await a.engine.ping(b.memberID)
        h.advance(4)
        #expect(await atB.read().count == 1)
        #expect(b.friend(a.memberID)?.isPaused == true)
    }

    @Test func aPingFromAMemberWithNoProfileCarriesAnEmptyName() async throws {
        let h = EngineHarness()
        let b = h.makeNode("b", displayName: "Bogdan")
        let key = try #require(b.engine.createGroup().key)
        try await b.engine.start()
        let atB = PingEventReader(b.engine)
        let stranger = FriendID(rawValue: 0x5717)
        let sentAtMillis = h.nowMillis
        let ping = try sealedFrame(.ping(PingPacket(from: stranger, to: b.memberID)), key: key, sentAtMillis: sentAtMillis)
        b.engine.ingestForTesting(ping)
        #expect(await atB.read() == [.pingReceived(from: stranger, name: "", at: Date(timeIntervalSince1970: Double(sentAtMillis) / 1000))])

        // A ping for someone else is ignored by the engine.
        let other = try sealedFrame(.ping(PingPacket(from: stranger, to: FriendID(rawValue: 1))), key: key, sentAtMillis: sentAtMillis + 1)
        b.engine.ingestForTesting(other)
        #expect(b.engine.currentGroupCounters().pingsForOthers == 1)
        #expect(await atB.read().count == 1)
    }

    @Test func pingWithNoGroupOrWhileStoppedDoesNothing() async throws {
        let h = EngineHarness()
        let lone = try await h.makeListener("lone")
        let peer = try await h.makeListener("peer")
        h.network.connect(lone.link, peer.link)
        h.settle()
        let link = try #require(lone.link.linkIDs(to: peer.link).first)
        await lone.engine.ping(FriendID(rawValue: 5))
        h.advance(5)
        #expect(lone.link.sentGroupFrames(on: link).isEmpty)
        #expect(!lone.engine.currentDiagnostics().recentLog.contains { $0.hasSuffix(" ping sent") })

        let (a, b) = try await h.makeGroupPair()
        a.engine.stop()
        let atB = PingEventReader(b.engine)
        await a.engine.ping(b.memberID)
        h.advance(5)
        #expect(await atB.read().isEmpty)
    }

    @Test func theCopiesStopWhenTheEngineStops() async throws {
        let h = EngineHarness()
        let (a, b) = try await h.makeGroupPair()
        let first = try #require(a.link.linkIDs(to: b.link).first)
        await a.engine.ping(b.memberID)
        h.settle()
        a.engine.stop()
        h.advance(0.5)
        try await a.engine.start()
        h.network.connect(a.link, b.link)
        h.settle()
        let second = try #require(a.link.linkIDs(to: b.link).first)
        h.advance(5)
        #expect(sentPings(a, on: [first, second]).count == 1)
    }
}
