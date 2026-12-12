import Foundation
import Testing
@testable import FriendFinderKit

/// The "phones around" estimate kept by `MeshRelay`.
@Suite struct RecentSenderTests {
    private let start = Date(timeIntervalSince1970: 1_797_076_800)

    @Test func countsDistinctSessionsHeardInTheLastMinute() {
        var record = RecentSenderRecord()
        record.record(SessionID(rawValue: 1), now: start)
        record.record(SessionID(rawValue: 2), now: start.addingTimeInterval(30))
        record.record(SessionID(rawValue: 1), now: start.addingTimeInterval(40))
        #expect(record.count(now: start.addingTimeInterval(40)) == 2)
        #expect(record.count(now: start.addingTimeInterval(90)) == 2)
        // Session 2 was last heard at 30 s: gone 61 s later; session 1 (40 s) still counts.
        #expect(record.count(now: start.addingTimeInterval(91)) == 1)
        #expect(record.count(now: start.addingTimeInterval(101)) == 0)
    }

    @Test func theCapEvictsTheLeastRecentlyHeard() {
        var record = RecentSenderRecord()
        let capacity = RecentSenderRecord.standardCapacity
        #expect(capacity == 2048)
        for index in 0..<capacity {
            record.record(SessionID(rawValue: UInt64(index + 1)), now: start.addingTimeInterval(Double(index) / 1000))
        }
        let later = start.addingTimeInterval(5)
        // Session 1 is heard again, so session 2 is now the least recently heard.
        record.record(SessionID(rawValue: 1), now: later)
        for extra in 0..<10 {
            record.record(SessionID(rawValue: UInt64(100_000 + extra)), now: later)
        }
        #expect(record.count(now: later) == capacity)
        // Sessions 2...11 were evicted. Once the first ones heard expire, only session 1
        // and the ten newcomers are left.
        let survivorsAt = later.addingTimeInterval(59)
        #expect(record.count(now: survivorsAt) == 11)
    }

    @Test func aTimeFarInTheFutureCountsAsExpired() {
        var record = RecentSenderRecord()
        record.record(SessionID(rawValue: 1), now: start.addingTimeInterval(600))
        // The wall clock went back ten minutes.
        #expect(record.count(now: start) == 0)
    }

    @Test func theRelayCountsAcceptedSendersButNeverItself() {
        let h = MeshHarness()
        let x = h.makeRelay("x")
        let r = h.makeRawNode("r")
        let onR = h.network.connect(r, x.link).onA
        h.settle()
        let first = SessionID(rawValue: 0x1111)
        let second = SessionID(rawValue: 0x2222)
        r.send(h.helloFrame(from: first).encoded(), to: .only(onR))
        r.send(h.groupFrame(from: second).encoded(), to: .only(onR))
        // A relayed copy of the same frame, a frame claiming x's own session, and a stale
        // frame are not new senders.
        r.send(h.groupFrame(from: second).encoded(), to: .only(onR))
        r.send(h.groupFrame(from: x.relay.sessionID, fill: 1).encoded(), to: .only(onR))
        r.send(h.groupFrame(from: SessionID(rawValue: 0x3333), sentAtMillis: h.nowMillis - 200_000).encoded(), to: .only(onR))
        h.settle()
        #expect(x.relay.recentSenderCount() == 2)

        // x's own frame echoed back is not counted either.
        let own = MeshFrame(header: x.relay.makeHeader(type: .ping, payloadLength: 53), payload: Data(count: 53))
        x.relay.send(own)
        h.settle()
        r.send(own.encoded(), to: .only(onR))
        h.settle()
        #expect(x.relay.recentSenderCount() == 2)

        h.clock.advance(by: 61)
        #expect(x.relay.recentSenderCount() == 0)

        r.send(h.groupFrame(from: second, fill: 2).encoded(), to: .only(onR))
        h.settle()
        #expect(x.relay.recentSenderCount() == 1)
        x.relay.stop()
        #expect(x.relay.recentSenderCount() == 0)
    }
}
