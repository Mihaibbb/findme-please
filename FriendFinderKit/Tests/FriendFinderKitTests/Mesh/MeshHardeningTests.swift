import Foundation
import Testing
@testable import FriendFinderKit

/// A mesh node `x` and a raw node `r` linked to it; returns r's ID for the link.
private func pair(config: MeshConfig = .standard) -> (MeshHarness, MeshTestNode, InMemoryLinkLayer, LinkID) {
    let h = MeshHarness()
    let x = h.makeRelay("x", config: config)
    let r = h.makeRawNode("r")
    let link = h.network.connect(r, x.link)
    h.settle()
    return (h, x, r, link.onA)
}

private func originate(from node: MeshTestNode, fill: UInt8 = 0x42) -> MeshFrame {
    let payload = GroupTag(rawValue: 0x1234).bytes + Data(repeating: fill, count: 52)
    let frame = MeshFrame(header: node.relay.makeHeader(type: .position, payloadLength: payload.count), payload: payload)
    node.relay.send(frame)
    return frame
}

@Suite struct MeshForgedHelloTests {
    @Test func aForgedSessionNeitherReplacesNorSilencesTheRealNeighbour() {
        let h = MeshHarness()
        let a = h.makeRelay("a")
        let x = h.makeRelay("x")
        let b = h.makeRelay("b")
        let r = h.makeRawNode("r")
        // x is peripheral on the links to b and r, so neither is preferred by role,
        // and r binds last: before the fix, x kept only the link to r for b's session.
        h.network.connect(a.link, x.link)
        h.network.connect(b.link, x.link)
        let onR = h.network.connect(r, x.link).onA
        h.settle()
        let xToB = x.link.linkIDs(to: b.link)[0]
        let xToR = x.link.linkIDs(to: r)[0]

        r.send(h.helloFrame(from: b.relay.sessionID).encoded(), to: .only(onR))
        h.settle()
        #expect(x.relay.neighbours()[xToR] == b.relay.sessionID)
        #expect(x.relay.degree() == 2)

        // x's own frames still reach b.
        let own = originate(from: x)
        h.settle()
        #expect(b.recorder.frames.map(\.frame) == [own])
        #expect(x.link.sentGroupFrames(on: xToB).count == 1)

        // a's frame reaches x from a, and a copy from r under b's session:
        // x's relay skips only those two links, so b still gets it.
        let fromA = originate(from: a, fill: 0x43)
        r.send(fromA.encoded(), to: .only(onR))
        h.settle()
        #expect(b.recorder.frames.map(\.frame.payload) == [own.payload, fromA.payload])
        #expect(x.link.sentGroupFrames(on: xToB).count == 2)
        #expect(x.link.sentGroupFrames(on: xToR).map(\.payload) == [own.payload])
        #expect(x.relay.counters().relayed == 1)
    }
}

@Suite struct MeshRelayBudgetTests {
    @Test func aFloodingLinkIsCappedAndAnotherLinkStillGetsThrough() {
        let h = MeshHarness()
        let x = h.makeRelay("x")
        let attacker = h.makeRawNode("attacker")
        let honest = h.makeRawNode("honest")
        let watcher = h.makeRawNode("watcher")
        let onAttacker = h.network.connect(attacker, x.link).onA
        let onHonest = h.network.connect(honest, x.link).onA
        h.network.connect(watcher, x.link)
        h.settle()
        let config = MeshConfig.standard
        let inboundBurst = Int(config.inboundBurst)
        let relayBurst = Int(config.relayBurstPerLink)

        // 300 distinct frames, one per sender, so only the link budgets bind.
        for frame in h.distinctGroupFrames(300, firstSender: 1) {
            attacker.send(frame.encoded(), to: .only(onAttacker))
        }
        let honestFrame = h.groupFrame(from: SessionID(rawValue: 0xabcd_0000_0000_0001), fill: 0x01)
        honest.send(honestFrame.encoded(), to: .only(onHonest))
        h.settle()

        let counters = x.relay.counters()
        #expect(x.recorder.frames.count == inboundBurst + 1)
        #expect(x.recorder.frames.contains { $0.frame == honestFrame })
        #expect(counters.received == inboundBurst + 1)
        #expect(counters.dropped == 300 - inboundBurst)
        #expect(counters.relayed == relayBurst + 1)
        #expect(counters.relayBudgetExceeded == inboundBurst - relayBurst)

        let toWatcher = x.link.sentGroupFrames(on: x.link.linkIDs(to: watcher)[0])
        #expect(toWatcher.count == relayBurst + 1)
        #expect(toWatcher.contains { $0.payload == honestFrame.payload && $0.header.senderID == honestFrame.header.senderID })
        // The honest frame goes back toward the attacker too; the flood never does.
        let toAttacker = x.link.sentGroupFrames(on: x.link.linkIDs(to: attacker)[0])
        #expect(toAttacker.map(\.header.senderID) == [honestFrame.header.senderID])
        #expect(x.link.sentGroupFrames(on: x.link.linkIDs(to: honest)[0]).count == relayBurst)
    }

    @Test func oneSenderIsCappedButEveryFrameIsDelivered() {
        let h = MeshHarness()
        let x = h.makeRelay("x")
        let r = h.makeRawNode("r")
        let watcher = h.makeRawNode("watcher")
        let onR = h.network.connect(r, x.link).onA
        h.network.connect(watcher, x.link)
        h.settle()
        let sender = SessionID.random()
        for index in 0..<20 {
            r.send(h.groupFrame(from: sender, fill: UInt8(index)).encoded(), to: .only(onR))
        }
        h.settle()

        let senderBurst = Int(MeshConfig.standard.relayBurstPerSender)
        #expect(senderBurst == 6)
        #expect(x.recorder.frames.count == 20)
        #expect(x.relay.counters().relayed == senderBurst)
        #expect(x.relay.counters().relayBudgetExceeded == 20 - senderBurst)
        #expect(x.link.sentGroupFrames(on: x.link.linkIDs(to: watcher)[0]).count == senderBurst)

        // The sender's bucket refills at 2 frames/s.
        h.clock.advance(by: 1)
        for index in 20..<25 {
            r.send(h.groupFrame(from: sender, fill: UInt8(index)).encoded(), to: .only(onR))
        }
        h.settle()
        #expect(x.relay.counters().relayed == senderBurst + 2)
    }

    @Test func senderTableEvictsTheLeastRecentlyUsed() {
        var config = MeshConfig.standard
        config.maxRelaySendersTracked = 3
        config.relayBurstPerSender = 1
        config.relayFramesPerSecondPerSender = 0
        config.relayBurstPerLink = 100
        var budget = RelayBudget(config: config)
        let link = LinkID(rawValue: "l")
        let now = Date(timeIntervalSince1970: 1_797_076_800)
        let (a, b, c, d) = (SessionID(rawValue: 1), SessionID(rawValue: 2), SessionID(rawValue: 3), SessionID(rawValue: 4))
        func allow(_ sender: SessionID) -> Bool {
            budget.allow(link: link, sender: sender, now: now)
        }

        #expect(allow(a))
        #expect(!allow(a))
        #expect(allow(b))
        #expect(allow(c))
        #expect(!allow(a)) // a is now the most recent
        #expect(allow(d))  // evicts b
        #expect(budget.trackedSenderCount == 3)
        #expect(!allow(a))
        #expect(allow(b))  // b starts over

        var standard = RelayBudget(config: .standard)
        for index in 0..<600 {
            _ = standard.allow(link: link, sender: SessionID(rawValue: UInt64(index)), now: now)
        }
        #expect(standard.trackedSenderCount == MeshConfig.standard.maxRelaySendersTracked)
    }
}

@Suite struct MeshDedupUnderLoadTests {
    /// Sends `first`, then about 59 distinct frames per second for 240 s, then `first` again.
    /// Returns whether the replay was recognised as a duplicate.
    private func replayIsDuplicate(dedupMaxCount: Int, framesPerSecond: Int) -> (duplicate: Bool, accepted: Int) {
        var config = MeshConfig.standard
        config.dedupMaxCount = dedupMaxCount
        let (h, x, r, onR) = pair(config: config)
        // Dated 120 s ahead (the edge of the skew window), so 240 s later it is
        // 120 s old and still inside the window.
        let first = h.groupFrame(from: SessionID(rawValue: 0xf1f1), sentAtMillis: h.nowMillis + 120_000)
        r.send(first.encoded(), to: .only(onR))
        var nextSender: UInt64 = 1
        for _ in 0..<240 {
            for frame in h.distinctGroupFrames(framesPerSecond, firstSender: nextSender) {
                r.send(frame.encoded(), to: .only(onR))
            }
            nextSender += UInt64(framesPerSecond)
            h.settle()
            h.clock.advance(by: 1)
        }
        let before = x.relay.counters()
        r.send(first.encoded(), to: .only(onR))
        h.settle()
        let after = x.relay.counters()
        return (after.duplicates == before.duplicates + 1 && after.received == before.received, before.received)
    }

    @Test func aReplayInsideTheSkewWindowIsStillADuplicate() {
        #expect(MeshConfig.standard.dedupMaxCount >= 16_384)
        let result = replayIsDuplicate(dedupMaxCount: MeshConfig.standard.dedupMaxCount, framesPerSecond: 59)
        #expect(result.accepted >= 14_000)
        #expect(result.duplicate)
    }

    @Test func theOldCacheSizeLetsTheSameReplayThrough() {
        // Control: with Bitchat's 1000 entries the replay is accepted again.
        let result = replayIsDuplicate(dedupMaxCount: 1000, framesPerSecond: 5)
        #expect(result.accepted == 1 + 240 * 5)
        #expect(!result.duplicate)
    }
}

@Suite struct MeshHelloStormTests {
    @Test func alternatingHellosProduceOneReadyPerWindow() {
        let (h, x, r, onR) = pair()
        let link = x.link.linkIDs(to: r)[0]
        let first = SessionID(rawValue: 0x1111)
        let second = SessionID(rawValue: 0x2222)
        for index in 0..<50 {
            r.send(h.helloFrame(from: index % 2 == 0 ? first : second).encoded(), to: .only(onR))
        }
        h.settle()
        #expect(x.recorder.neighbourChanges == [.ready(link, first)])
        #expect(x.relay.neighbours() == [link: first])
        #expect(x.relay.counters().received == 25)
        #expect(x.relay.counters().dropped == 25)

        // Still inside the window.
        h.clock.advance(by: 4)
        r.send(h.helloFrame(from: second).encoded(), to: .only(onR))
        h.settle()
        #expect(x.recorder.neighbourChanges.count == 1)

        // 5 s after the bind, a changed session is accepted once more.
        h.clock.advance(by: 1)
        r.send(h.helloFrame(from: second).encoded(), to: .only(onR))
        r.send(h.helloFrame(from: first).encoded(), to: .only(onR))
        h.settle()
        #expect(x.recorder.neighbourChanges == [.ready(link, first), .ready(link, second)])
        #expect(x.relay.neighbours() == [link: second])
    }
}

@Suite struct MeshCounterTests {
    @Test func duplicatesAndDropsMoveSeparately() {
        let (h, x, r, onR) = pair()
        let frame = h.groupFrame(from: SessionID.random())
        r.send(frame.encoded(), to: .only(onR))
        r.send(frame.encoded(), to: .only(onR))
        r.send(frame.encoded(), to: .only(onR))
        var malformed = h.groupFrame(from: SessionID.random(), fill: 1).encoded()
        malformed[0] = 2
        r.send(malformed, to: .only(onR))
        h.settle()

        let counters = x.relay.counters()
        #expect(counters.received == 1)
        #expect(counters.duplicates == 2)
        #expect(counters.dropped == 1)
        // The only link is the one it came from: nothing is handed to the link layer.
        #expect(counters.relayed == 0)
        #expect(counters.relayBudgetExceeded == 0)
        #expect(x.link.sentGroupFrames(on: x.link.linkIDs(to: r)[0]).isEmpty)
    }
}

@Suite struct MeshClockTests {
    @Test func sentAtKeepsIncreasingAfterASmallStepBack() {
        let h = MeshHarness()
        let x = h.makeRelay("x")
        let start = x.relay.makeHeader(type: .position, payloadLength: 60).sentAtMillis
        #expect(start == h.nowMillis)

        h.clock.advance(by: -30)
        var last = start
        for _ in 0..<5 {
            let next = x.relay.makeHeader(type: .position, payloadLength: 60).sentAtMillis
            #expect(next > last)
            last = next
        }
        #expect(last == start + 5)

        // Once the clock is past the last value again, sentAt follows it.
        h.clock.advance(by: 31)
        #expect(x.relay.makeHeader(type: .position, payloadLength: 60).sentAtMillis == h.nowMillis)
    }

    @Test func sentAtFollowsALargeStepBack() {
        let h = MeshHarness()
        let x = h.makeRelay("x")
        let start = x.relay.makeHeader(type: .position, payloadLength: 60).sentAtMillis
        h.clock.advance(by: -600)
        let after = x.relay.makeHeader(type: .position, payloadLength: 60).sentAtMillis
        #expect(after == h.nowMillis)
        #expect(after == start - 600_000)
    }

    @Test func ingressPruningContinuesAfterTheClockGoesBack() {
        let (h, x, r, onR) = pair()
        for frame in h.distinctGroupFrames(3, firstSender: 1) {
            r.send(frame.encoded(), to: .only(onR))
        }
        h.settle()
        #expect(x.relay.ingressRecordCount() == 3)

        h.clock.advance(by: -600)
        r.send(h.groupFrame(from: SessionID(rawValue: 100)).encoded(), to: .only(onR))
        h.settle()
        #expect(x.relay.ingressRecordCount() == 1)

        h.clock.advance(by: 4)
        r.send(h.groupFrame(from: SessionID(rawValue: 101)).encoded(), to: .only(onR))
        h.settle()
        #expect(x.relay.ingressRecordCount() == 1)
        #expect(x.relay.counters().received == 5)
    }
}
