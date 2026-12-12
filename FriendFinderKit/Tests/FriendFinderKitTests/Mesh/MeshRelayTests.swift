import Foundation
import Testing
@testable import FriendFinderKit

@Suite struct MeshAcceptanceTests {
    /// A mesh node `x` and a raw node `r` linked to it.
    private func pair() -> (MeshHarness, MeshTestNode, InMemoryLinkLayer, LinkID) {
        let h = MeshHarness()
        let x = h.makeRelay("x")
        let r = h.makeRawNode("r")
        let link = h.network.connect(r, x.link)
        h.settle()
        return (h, x, r, link.onA)
    }

    @Test func dropsFramesCarryingOwnSessionID() {
        let (h, x, r, onR) = pair()
        r.send(h.groupFrame(from: x.relay.sessionID).encoded(), to: .only(onR))
        h.settle()
        #expect(x.recorder.frames.isEmpty)
        #expect(x.relay.counters().dropped == 1)

        // An echo of a frame x sent itself is dropped too, counted as a duplicate.
        let own = MeshFrame(header: x.relay.makeHeader(type: .ping, payloadLength: 53), payload: Data(count: 53))
        x.relay.send(own)
        h.settle()
        #expect(r.sentFrames(on: onR).count == 1)
        r.send(own.encoded(), to: .only(onR))
        h.settle()
        #expect(x.recorder.frames.isEmpty)
        #expect(x.relay.counters().dropped == 1)
        #expect(x.relay.counters().duplicates == 1)
    }

    @Test func enforcesTimestampSkewWindow() {
        let (h, x, r, onR) = pair()
        let sender = SessionID.random()
        let now = h.nowMillis
        let cases: [(offset: Int64, accepted: Bool)] = [
            (-121_000, false), (121_000, false), (-119_000, true), (119_000, true),
        ]
        for (index, entry) in cases.enumerated() {
            let sentAt = UInt64(Int64(now) + entry.offset)
            let frame = h.groupFrame(from: sender, sentAtMillis: sentAt, fill: UInt8(index))
            r.send(frame.encoded(), to: .only(onR))
        }
        h.settle()
        let accepted = x.recorder.frames.map(\.frame.header.sentAtMillis)
        #expect(accepted == [now - 119_000, now + 119_000])
        #expect(x.relay.counters().received == 2)
        #expect(x.relay.counters().dropped == 2)
    }

    @Test func deliversADuplicateUpwardOnce() {
        let (h, x, r, onR) = pair()
        let frame = h.groupFrame(from: SessionID.random())
        var lowerTTL = frame
        lowerTTL.header.ttl = 3
        r.send(frame.encoded(), to: .only(onR))
        r.send(frame.encoded(), to: .only(onR))
        r.send(lowerTTL.encoded(), to: .only(onR)) // TTL is not part of the dedup key
        h.settle()
        #expect(x.recorder.frames.count == 1)
        #expect(x.recorder.frames.first?.frame == frame)
        #expect(x.recorder.frames.first?.link == x.link.linkIDs(to: r).first)
        #expect(x.relay.counters().received == 1)
        #expect(x.relay.counters().duplicates == 2)
        #expect(x.relay.counters().dropped == 0)
    }

    @Test func dropsUnknownTypeAndNonZeroFlagsWithoutRelaying() {
        let h = MeshHarness()
        let x = h.makeRelay("x")
        let c = h.makeRelay("c")
        let r = h.makeRawNode("r")
        let onR = h.network.connect(r, x.link).onA
        h.network.connect(x.link, c.link)
        h.settle()

        var unknownType = h.groupFrame(from: SessionID.random()).encoded()
        unknownType[1] = 0x13
        var flagged = h.groupFrame(from: SessionID.random(), fill: 1).encoded()
        flagged[11] = 0x01
        r.send(unknownType, to: .only(onR))
        r.send(flagged, to: .only(onR))
        h.settle()

        #expect(x.recorder.frames.isEmpty)
        #expect(x.relay.counters().dropped == 2)
        #expect(x.relay.counters().relayed == 0)
        #expect(x.link.sentGroupFrames(on: x.link.linkIDs(to: c.link)[0]).isEmpty)
        #expect(c.recorder.frames.isEmpty)
    }

    @Test func rateLimitsEachLinkAndRefillsWithTheClock() {
        let (h, x, r, onR) = pair()
        #expect(MeshConfig.standard.inboundBurst == 120)
        #expect(MeshConfig.standard.inboundFramesPerSecond == 60)
        for frame in h.distinctGroupFrames(300, firstSender: 1) {
            r.send(frame.encoded(), to: .only(onR))
        }
        h.network.deliverAll()
        #expect(x.recorder.frames.count == 120)
        #expect(x.relay.counters().received == 120)
        #expect(x.relay.counters().dropped == 180)

        // One second refills 60 tokens.
        h.clock.advance(by: 1)
        for frame in h.distinctGroupFrames(90, firstSender: 1_000) {
            r.send(frame.encoded(), to: .only(onR))
        }
        h.network.deliverAll()
        #expect(x.recorder.frames.count == 180)
        #expect(x.relay.counters().dropped == 210)

        // The bucket never holds more than the burst.
        h.clock.advance(by: 60)
        for frame in h.distinctGroupFrames(150, firstSender: 2_000) {
            r.send(frame.encoded(), to: .only(onR))
        }
        h.network.deliverAll()
        #expect(x.recorder.frames.count == 300)
        #expect(x.relay.counters().dropped == 240)
    }

    @Test func rateLimitIsPerLink() {
        let h = MeshHarness()
        let x = h.makeRelay("x")
        let r1 = h.makeRawNode("r1")
        let r2 = h.makeRawNode("r2")
        let on1 = h.network.connect(r1, x.link).onA
        let on2 = h.network.connect(r2, x.link).onA
        h.settle()
        let first = h.distinctGroupFrames(150, firstSender: 1)
        let second = h.distinctGroupFrames(150, firstSender: 1_000)
        for index in 0..<150 {
            r1.send(first[index].encoded(), to: .only(on1))
            r2.send(second[index].encoded(), to: .only(on2))
        }
        h.network.deliverAll()
        #expect(x.recorder.frames.count == 240)
    }
}

@Suite struct MeshFloodTests {
    private func originate(from node: MeshTestNode, fill: UInt8 = 0x42, to target: LinkTarget = .all) -> MeshFrame {
        let payload = GroupTag(rawValue: 0x1234).bytes + Data(repeating: fill, count: 52)
        let frame = MeshFrame(header: node.relay.makeHeader(type: .position, payloadLength: payload.count), payload: payload)
        node.relay.send(frame, to: target)
        return frame
    }

    @Test func hopLimitOnALineOfTen() {
        let h = MeshHarness()
        let nodes = (0..<10).map { h.makeRelay("n\($0)") }
        for index in 0..<9 {
            h.network.connect(nodes[index].link, nodes[index + 1].link)
        }
        h.settle()
        #expect(nodes.allSatisfy { $0.relay.degree() <= 2 })

        let frame = originate(from: nodes[0])
        h.settle()

        // RelayController at degree <= 2 relays with newTTL = min(ttl, 7) - 1 and not at all
        // when min(ttl, 7) <= 1. Node k (k >= 1) hears TTL 8 - k, so nodes 1...7 deliver
        // (TTL 7...1) and node 7 does not relay: exactly 7 nodes beyond the origin.
        let delivering = nodes.filter { !$0.recorder.frames.isEmpty }.map(\.name)
        #expect(delivering == (1...7).map { "n\($0)" })
        #expect(delivering.count == 7)
        for k in 1...7 {
            let received = nodes[k].recorder.frames
            #expect(received.count == 1)
            #expect(received.first?.frame.header.ttl == UInt8(8 - k))
            #expect(received.first?.frame.payload == frame.payload)
        }
        #expect(nodes[7].link.sentGroupFrames(on: nodes[7].link.linkIDs(to: nodes[8].link)[0]).isEmpty)
        #expect(nodes[7].relay.counters().relayed == 0)
        #expect(nodes[8].relay.counters().received == 2) // hellos only
    }

    @Test func relayNeverGoesBackOnTheIngressLink() {
        let h = MeshHarness()
        let a = h.makeRelay("a")
        let b = h.makeRelay("b")
        let c = h.makeRelay("c")
        h.network.connect(a.link, b.link)
        h.network.connect(a.link, b.link, additionalLink: true)
        h.network.connect(b.link, c.link)
        h.settle()
        let aToB = a.link.linkIDs(to: b.link)
        let bToA = b.link.linkIDs(to: a.link)
        let bToC = b.link.linkIDs(to: c.link)[0]
        #expect(aToB.count == 2)
        #expect(b.relay.degree() == 2)

        _ = originate(from: a, to: .only(aToB[1]))
        h.settle()

        #expect(b.recorder.frames.count == 1)
        #expect(b.recorder.frames.first?.link == bToA[1])
        #expect(c.recorder.frames.count == 1)
        // Not back on the link it came from; the other link to the same session
        // is not skipped (a session claim proves nothing), and a drops the echo.
        #expect(b.link.sentGroupFrames(on: bToA[1]).isEmpty)
        #expect(b.link.sentGroupFrames(on: bToA[0]).count == 1)
        #expect(b.link.sentGroupFrames(on: bToC).count == 1)
        #expect(c.link.sentGroupFrames(on: c.link.linkIDs(to: b.link)[0]).isEmpty)
        #expect(a.recorder.frames.isEmpty)
        #expect(a.relay.counters().duplicates == 1)
        #expect(a.relay.counters().dropped == 0)
    }

    @Test func originatedBroadcastUsesEveryLink() {
        let h = MeshHarness()
        let a = h.makeRelay("a")
        let b = h.makeRelay("b")
        h.network.connect(a.link, b.link)
        h.network.connect(a.link, b.link, additionalLink: true)
        h.settle()
        let aToB = a.link.linkIDs(to: b.link)
        let bToA = b.link.linkIDs(to: a.link)

        _ = originate(from: a)
        h.settle()

        // Both links carry it; b delivers it once and counts the second copy as a duplicate.
        #expect(a.link.sentGroupFrames(on: aToB[0]).count == 1)
        #expect(a.link.sentGroupFrames(on: aToB[1]).count == 1)
        #expect(b.recorder.frames.count == 1)
        #expect(b.relay.counters().duplicates == 1)
        // Both links delivered it to b, so b relays it on neither.
        #expect(bToA.allSatisfy { b.link.sentGroupFrames(on: $0).isEmpty })
        #expect(b.relay.counters().relayed == 0)
    }

    @Test(arguments: [3, 5])
    func fullMeshDeliversEachFrameOnce(size: Int) {
        let h = MeshHarness()
        let nodes = (0..<size).map { h.makeRelay("m\($0)") }
        for i in 0..<size {
            for j in (i + 1)..<size {
                h.network.connect(nodes[i].link, nodes[j].link)
            }
        }
        h.settle()
        #expect(nodes.allSatisfy { $0.relay.degree() == size - 1 })

        // Several frames from several origins, so different jitter draws are exercised.
        let rounds = 10
        for round in 0..<rounds {
            _ = originate(from: nodes[round % size], fill: UInt8(round))
            h.settle()
        }
        for (index, node) in nodes.enumerated() {
            let own = (0..<rounds).filter { $0 % size == index }.count
            #expect(node.recorder.frames.count == rounds - own, "node \(node.name)")
            let ids = node.recorder.frames.map { IngressLinkRegistry.messageID(for: $0.frame) }
            #expect(Set(ids).count == ids.count)
        }
    }
}

@Suite struct MeshRelayCancellationTests {
    /// Mesh node `x` with raw neighbours. The first `helloCount` of them say hello, so
    /// they count in x's degree; the rest stay anonymous but can still receive relays.
    private func star(
        neighbours: Int,
        helloCount: Int,
        cancelsRelayOnDuplicate: Bool = true
    ) -> (MeshHarness, MeshTestNode, [InMemoryLinkLayer], [LinkID]) {
        let h = MeshHarness()
        var config = MeshConfig.standard
        config.cancelsRelayOnDuplicate = cancelsRelayOnDuplicate
        let x = h.makeRelay("x", config: config)
        var raws: [InMemoryLinkLayer] = []
        var links: [LinkID] = []
        for index in 0..<neighbours {
            let raw = h.makeRawNode("r\(index)")
            links.append(h.network.connect(raw, x.link).onA)
            raws.append(raw)
        }
        h.settle()
        for index in 0..<helloCount {
            raws[index].send(h.helloFrame(from: SessionID.random()).encoded(), to: .only(links[index]))
        }
        h.settle()
        return (h, x, raws, links)
    }

    @Test func duplicateFromAnotherNeighbourCancelsTheRelayAboveDegreeTwo() {
        let (h, x, raws, links) = star(neighbours: 3, helloCount: 3)
        #expect(x.relay.degree() == 3)
        let frame = h.groupFrame(from: SessionID.random())

        raws[0].send(frame.encoded(), to: .only(links[0]))
        h.network.deliverAll()
        #expect(h.scheduler.pendingCount == 1)

        var copy = frame
        copy.header.ttl = 6
        raws[1].send(copy.encoded(), to: .only(links[1]))
        h.network.deliverAll()
        #expect(h.scheduler.pendingCount == 0)

        h.settle()
        #expect(x.recorder.frames.count == 1)
        #expect(x.relay.counters().relayed == 0)
        #expect(x.link.sentGroupFrames(on: x.link.linkIDs(to: raws[2])[0]).isEmpty)
    }

    @Test func duplicateDoesNotCancelByDefault() {
        #expect(MeshConfig.standard.cancelsRelayOnDuplicate == false)
        let (h, x, raws, links) = star(neighbours: 3, helloCount: 3, cancelsRelayOnDuplicate: false)
        let frame = h.groupFrame(from: SessionID.random())

        raws[0].send(frame.encoded(), to: .only(links[0]))
        h.network.deliverAll()
        #expect(h.scheduler.pendingCount == 1)

        var copy = frame
        copy.header.ttl = 6
        raws[1].send(copy.encoded(), to: .only(links[1]))
        h.network.deliverAll()
        #expect(h.scheduler.pendingCount == 1)

        h.settle()
        #expect(x.recorder.frames.count == 1)
        #expect(x.relay.counters().relayed == 1)
    }

    @Test func duplicateFromTheSameNeighbourDoesNotCancel() {
        let (h, x, raws, links) = star(neighbours: 3, helloCount: 3)
        let frame = h.groupFrame(from: SessionID.random())
        raws[0].send(frame.encoded(), to: .only(links[0]))
        raws[0].send(frame.encoded(), to: .only(links[0]))
        h.network.deliverAll()
        #expect(h.scheduler.pendingCount == 1)

        h.settle()
        #expect(x.relay.counters().relayed == 1)
        #expect(x.link.sentGroupFrames(on: x.link.linkIDs(to: raws[0])[0]).isEmpty)
        #expect(x.link.sentGroupFrames(on: x.link.linkIDs(to: raws[1])[0]).count == 1)
        #expect(x.link.sentGroupFrames(on: x.link.linkIDs(to: raws[2])[0]).count == 1)
    }

    @Test func duplicateDoesNotCancelAtDegreeTwo() {
        // r2 never says hello, so x's degree is 2, yet r2 can still receive the relay.
        let (h, x, raws, links) = star(neighbours: 3, helloCount: 2)
        #expect(x.relay.degree() == 2)
        let frame = h.groupFrame(from: SessionID.random())

        raws[0].send(frame.encoded(), to: .only(links[0]))
        h.network.deliverAll()
        #expect(h.scheduler.pendingCount == 1)

        raws[1].send(frame.encoded(), to: .only(links[1]))
        h.network.deliverAll()
        #expect(h.scheduler.pendingCount == 1)

        h.settle()
        #expect(x.relay.counters().relayed == 1)
        let relayed = x.link.sentGroupFrames(on: x.link.linkIDs(to: raws[2])[0])
        #expect(relayed.count == 1)
        #expect(relayed.first?.header.ttl == 6)
        // Both neighbours that delivered it are skipped.
        #expect(x.link.sentGroupFrames(on: x.link.linkIDs(to: raws[0])[0]).isEmpty)
        #expect(x.link.sentGroupFrames(on: x.link.linkIDs(to: raws[1])[0]).isEmpty)
    }
}

@Suite struct MeshHelloTests {
    @Test func helloOncePerLinkAndNeighboursCountSessions() {
        let h = MeshHarness()
        let a = h.makeRelay("a")
        let b = h.makeRelay("b")
        let c = h.makeRelay("c")
        h.network.connect(a.link, b.link)
        h.network.connect(a.link, b.link, additionalLink: true)
        h.network.connect(a.link, c.link)
        h.settle()

        let aToB = a.link.linkIDs(to: b.link)
        let aToC = a.link.linkIDs(to: c.link)[0]
        for link in aToB + [aToC] {
            let hellos = a.link.sentHellos(on: link)
            #expect(hellos.count == 1)
            #expect(hellos.first?.header.ttl == 0)
            #expect(hellos.first?.header.senderID == a.relay.sessionID)
            #expect(hellos.first?.payload.isEmpty == true)
        }

        let bSession = b.relay.sessionID
        #expect(a.relay.neighbours() == [aToB[0]: bSession, aToB[1]: bSession, aToC: c.relay.sessionID])
        #expect(a.relay.degree() == 2)
        #expect(b.relay.degree() == 1)
        #expect(a.recorder.neighbourChanges == [
            .ready(aToB[0], bSession), .ready(aToB[1], bSession), .ready(aToC, c.relay.sessionID),
        ])
        #expect(a.recorder.frames.isEmpty)
        #expect(b.recorder.frames.isEmpty)

        h.network.disconnect(a.link, b.link)
        h.settle()
        #expect(a.recorder.neighbourChanges.suffix(2) == [.gone(aToB[0]), .gone(aToB[1])])
        #expect(a.relay.neighbours() == [aToC: c.relay.sessionID])
        #expect(a.relay.degree() == 1)
    }

    @Test func helloIsNeverRelayed() {
        let h = MeshHarness()
        let b = h.makeRelay("b")
        let c = h.makeRelay("c")
        let r = h.makeRawNode("r")
        let onR = h.network.connect(r, b.link).onA
        h.network.connect(b.link, c.link)
        h.settle()

        // Even with TTL headroom.
        var hello = h.helloFrame(from: SessionID.random())
        hello.header.ttl = 7
        r.send(hello.encoded(), to: .only(onR))
        h.settle()

        #expect(b.relay.degree() == 2)
        let bToC = b.link.linkIDs(to: c.link)[0]
        #expect(b.link.sentFrames(on: bToC).count == 1) // b's own hello
        #expect(c.relay.neighbours().values.sorted { $0.rawValue < $1.rawValue } == [b.relay.sessionID])
        #expect(h.scheduler.pendingCount == 0)
        #expect(b.recorder.frames.isEmpty)
        #expect(c.recorder.frames.isEmpty)
    }

    @Test func helloWithAPayloadIsDropped() {
        let h = MeshHarness()
        let x = h.makeRelay("x")
        let r = h.makeRawNode("r")
        let onR = h.network.connect(r, x.link).onA
        h.settle()
        let bad = MeshFrame(
            header: MeshFrameHeader(type: .hello, ttl: 0, sentAtMillis: h.nowMillis, payloadLength: 4, senderID: .random()),
            payload: Data([1, 2, 3, 4])
        )
        r.send(bad.encoded(), to: .only(onR))
        h.settle()
        #expect(x.relay.degree() == 0)
        #expect(x.recorder.neighbourChanges.isEmpty)
        #expect(x.relay.counters().dropped == 1)
    }

    @Test func repeatedHelloOnALinkIsReadyOnce() {
        let h = MeshHarness()
        let x = h.makeRelay("x")
        let r = h.makeRawNode("r")
        let onR = h.network.connect(r, x.link).onA
        h.settle()
        let session = SessionID.random()
        r.send(h.helloFrame(from: session).encoded(), to: .only(onR))
        h.clock.advance(by: 1)
        r.send(h.helloFrame(from: session).encoded(), to: .only(onR))
        h.settle()
        #expect(x.recorder.neighbourChanges == [.ready(x.link.linkIDs(to: r)[0], session)])
    }
}

@Suite struct MeshLifecycleTests {
    @Test func stopCancelsRelaysAndStartWorksAgain() {
        let h = MeshHarness()
        let a = h.makeRelay("a")
        let x = h.makeRelay("x")
        let b = h.makeRelay("b")
        h.network.connect(a.link, x.link)
        h.network.connect(x.link, b.link)
        h.settle()

        let first = MeshFrame(header: a.relay.makeHeader(type: .position, payloadLength: 60), payload: Data(count: 60))
        a.relay.send(first)
        h.network.deliverAll()
        #expect(x.recorder.frames.count == 1)
        #expect(h.scheduler.pendingCount == 1)

        let xLinks = x.relay.neighbours().keys.sorted { $0.rawValue < $1.rawValue }
        x.relay.stop()
        #expect(h.scheduler.pendingCount == 0)
        #expect(x.relay.neighbours().isEmpty)
        #expect(x.recorder.neighbourChanges.suffix(2) == xLinks.map { .gone($0) })
        h.scheduler.runAll()
        h.settle()
        #expect(b.recorder.frames.isEmpty)
        #expect(x.relay.counters().relayed == 0)
        #expect(a.relay.neighbours().isEmpty)
        #expect(b.relay.neighbours().isEmpty)

        // Sending while stopped does nothing.
        let sentBefore = x.relay.counters().sent
        x.relay.send(MeshFrame(header: x.relay.makeHeader(type: .ping, payloadLength: 0), payload: Data()))
        #expect(x.relay.counters().sent == sentBefore)

        x.relay.start()
        h.network.connect(a.link, x.link)
        h.network.connect(x.link, b.link)
        h.settle()
        #expect(x.relay.degree() == 2)

        let second = MeshFrame(header: a.relay.makeHeader(type: .position, payloadLength: 60), payload: Data(repeating: 1, count: 60))
        a.relay.send(second)
        h.settle()
        #expect(b.recorder.frames.map(\.frame.payload) == [second.payload])
        #expect(x.relay.counters().relayed == 1)
    }

    @Test func makeHeaderBumpsWithinTheSameMillisecond() {
        let h = MeshHarness()
        let x = h.makeRelay("x")
        let now = h.nowMillis
        let first = x.relay.makeHeader(type: .position, payloadLength: 60)
        let second = x.relay.makeHeader(type: .position, payloadLength: 60)
        let ping = x.relay.makeHeader(type: .ping, payloadLength: 53)
        #expect(first.sentAtMillis == now)
        #expect(second.sentAtMillis == now + 1)
        #expect(ping.sentAtMillis == now)
        #expect(first.ttl == 7)
        #expect(first.senderID == x.relay.sessionID)
        #expect(first.payloadLength == 60)

        h.clock.advance(by: 1)
        #expect(x.relay.makeHeader(type: .position, payloadLength: 60).sentAtMillis == now + 1_000)
    }

    @Test func forwardsAvailability() {
        let h = MeshHarness()
        let x = h.makeRelay("x")
        let seen = MeshRecorderBox<LinkLayerAvailability>()
        x.relay.setAvailabilityHandler { seen.append($0) }
        h.settle()
        x.link.setAvailability(.poweredOff)
        h.settle()
        #expect(seen.values == [.ready, .poweredOff])
    }

    @Test func refusesOversizedOrInconsistentFrames() {
        let h = MeshHarness()
        let x = h.makeRelay("x")
        let r = h.makeRawNode("r")
        h.network.connect(r, x.link)
        h.settle()
        let sentBefore = x.relay.counters().sent

        let tooBig = MeshFrame(header: x.relay.makeHeader(type: .profile, payloadLength: 159), payload: Data(count: 159))
        x.relay.send(tooBig)
        var mismatched = MeshFrame(header: x.relay.makeHeader(type: .profile, payloadLength: 60), payload: Data(count: 60))
        mismatched.payload.append(0)
        x.relay.send(mismatched)
        #expect(x.relay.counters().sent == sentBefore)

        let largest = MeshFrame(header: x.relay.makeHeader(type: .profile, payloadLength: 158), payload: Data(count: 158))
        x.relay.send(largest)
        #expect(x.relay.counters().sent == sentBefore + 1)
    }
}

final class MeshRecorderBox<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [Value] = []

    var values: [Value] {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }

    func append(_ value: Value) {
        lock.lock()
        stored.append(value)
        lock.unlock()
    }
}
