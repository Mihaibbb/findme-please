import Foundation
import Testing
@testable import FriendFinderKit

@Suite struct AnnouncementContentRecordTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func key(_ byte: UInt8) -> AnnouncementContentKey {
        AnnouncementContentKey(payload: Data(repeating: byte, count: 90))
    }

    @Test func anEntryLivesUntilItsExpiryAndIsNeverShortened() {
        var record = AnnouncementContentRecord()
        record.hold(key(1), until: now.addingTimeInterval(300), now: now)
        record.hold(key(1), until: now.addingTimeInterval(3600), now: now)
        record.hold(key(1), until: now.addingTimeInterval(10), now: now)
        #expect(record.expiry(of: key(1), now: now) == now.addingTimeInterval(3600))
        #expect(record.contains(key(1), now: now.addingTimeInterval(3599)))
        #expect(!record.contains(key(1), now: now.addingTimeInterval(3600)))
        #expect(!record.contains(key(2), now: now))
    }

    @Test func anExpiryAlreadyPastAddsNothingAndTheLifetimeIsClamped() {
        var record = AnnouncementContentRecord()
        record.hold(key(1), until: now.addingTimeInterval(-1), now: now)
        #expect(record.count == 0)
        record.hold(key(2), until: now.addingTimeInterval(10 * 86_400), now: now)
        #expect(record.expiry(of: key(2), now: now) == now.addingTimeInterval(AnnouncementContentRecord.maxLifetime))
    }

    @Test func aClockThatWentBackFarDoesNotPinAnEntry() {
        var record = AnnouncementContentRecord()
        record.hold(key(1), until: now.addingTimeInterval(300), now: now)
        let earlier = now.addingTimeInterval(-2 * 86_400)
        #expect(!record.contains(key(1), now: earlier))
    }

    @Test func pastTheCapTheEntryThatExpiresFirstIsEvicted() {
        var record = AnnouncementContentRecord(capacity: 3)
        record.hold(key(1), until: now.addingTimeInterval(3600), now: now)
        record.hold(key(2), until: now.addingTimeInterval(300), now: now) // a part nobody verified
        record.hold(key(3), until: now.addingTimeInterval(7200), now: now)
        record.hold(key(4), until: now.addingTimeInterval(1800), now: now)
        #expect(record.count == 3)
        #expect(!record.contains(key(2), now: now))
        for held in [key(1), key(3), key(4)] {
            #expect(record.contains(held, now: now))
        }
        // Expired entries go first, before anything live is evicted.
        record.hold(key(5), until: now.addingTimeInterval(4000), now: now.addingTimeInterval(1900))
        #expect(record.count == 3)
        #expect(!record.contains(key(4), now: now.addingTimeInterval(1900)))
        #expect(record.contains(key(1), now: now.addingTimeInterval(1900)))
    }

    @Test func theStandardCapIs512() {
        var record = AnnouncementContentRecord()
        for index in 0..<600 {
            record.hold(
                AnnouncementContentKey(payload: Data("part \(index)".utf8)),
                until: now.addingTimeInterval(300 + Double(index)),
                now: now
            )
        }
        #expect(record.count == 512)
        // The 88 that expire first are gone.
        #expect(!record.contains(AnnouncementContentKey(payload: Data("part 87".utf8)), now: now))
        #expect(record.contains(AnnouncementContentKey(payload: Data("part 88".utf8)), now: now))
    }
}

/// r (raw) - x (relay) - n (relay): r sends announcement frames, x delivers and relays to n.
@Suite struct MeshAnnouncementContentTests {
    private struct Line {
        let h: MeshHarness
        let x: MeshTestNode
        let n: MeshTestNode
        let r: InMemoryLinkLayer
        let rToX: LinkID
        let xToN: LinkID

        /// A fresh frame around `payload`, as some other phone sends it, from r.
        func sendFromR(_ payload: Data) {
            let header = MeshFrameHeader(
                type: .announcement, ttl: 7, sentAtMillis: h.nowMillis,
                payloadLength: UInt16(payload.count), senderID: SessionID.random()
            )
            r.send(MeshFrame(header: header, payload: payload).encoded(), to: .only(rToX))
            h.settle()
        }

        var deliveredAtX: Int { x.recorder.frames.count }
        var relayedToN: Int { x.link.sentAnnouncementFrames(on: xToN).count }

        func advance(_ seconds: TimeInterval) {
            h.clock.advance(by: seconds)
            h.scheduler.runDue(advancing: seconds)
            h.settle()
        }
    }

    private func line() -> Line {
        let h = MeshHarness()
        let x = h.makeRelay("x")
        let n = h.makeRelay("n")
        let r = h.makeRawNode("r")
        let rToX = h.network.connect(r, x.link).onA
        h.network.connect(x.link, n.link)
        h.settle()
        return Line(h: h, x: x, n: n, r: r, rToX: rToX, xToN: x.link.linkIDs(to: n.link)[0])
    }

    private let payload = Data((0..<120).map { UInt8($0 & 0xff) })

    @Test func aVerifiedPartIsHeldUntilItExpiresSoALaterCopyNeitherArrivesNorIsRelayed() {
        let l = line()
        l.sendFromR(payload)
        #expect(l.deliveredAtX == 1)
        #expect(l.relayedToN == 1)
        // The engine verified it: valid for another hour.
        l.x.relay.holdAnnouncementContent(payload, until: l.h.clock.now().addingTimeInterval(3600))

        for _ in 0..<5 {
            l.advance(305) // past the old 300 s dedup lifetime each time
            l.sendFromR(payload)
        }
        #expect(l.deliveredAtX == 1)
        #expect(l.relayedToN == 1)
        #expect(l.x.relay.counters().duplicates == 5)

        // Once the part has expired it is new again (and the engine will refuse it).
        l.advance(3600)
        l.sendFromR(payload)
        #expect(l.deliveredAtX == 2)
    }

    @Test func aPartNobodyVerifiedCountsAsSeenFor300Seconds() {
        let l = line()
        l.sendFromR(payload)
        l.advance(299)
        l.sendFromR(payload)
        #expect(l.deliveredAtX == 1)
        #expect(l.relayedToN == 1)
        l.advance(2)
        l.sendFromR(payload)
        #expect(l.deliveredAtX == 2)
    }

    @Test func ownSendsRefreshThePart() {
        let l = line()
        for _ in 0..<4 {
            let header = l.x.relay.makeHeader(type: .announcement, payloadLength: payload.count)
            l.x.relay.send(MeshFrame(header: header, payload: payload))
            l.h.settle()
            l.advance(200)
        }
        // 800 s after the first send, 200 s after the last: still seen.
        l.sendFromR(payload)
        #expect(l.deliveredAtX == 0)
        // With the part's expiry, a send holds it that long.
        let header = l.x.relay.makeHeader(type: .announcement, payloadLength: payload.count)
        let until = l.h.clock.now().addingTimeInterval(5400)
        l.x.relay.send(MeshFrame(header: header, payload: payload), announcementValidUntil: until)
        #expect(l.x.relay.announcementContentExpiry(payload) == until)
    }

    @Test func otherFrameTypesAreUnaffected() {
        let l = line()
        let frame = l.h.groupFrame(from: SessionID.random())
        l.r.send(frame.encoded(), to: .only(l.rToX))
        l.h.settle()
        #expect(l.deliveredAtX == 1)
        #expect(l.x.relay.announcementContentCount() == 0)
    }
}
