import CryptoKit
import Foundation
import Testing
@testable import FriendFinderKit

/// Rule 4a for Drop Sync (WIRE_FORMAT §6 and §14): a drop or a pass that verified is held as
/// seen by the mesh until the drop ends or the pass expires, so copies sent again (every
/// 0.5 s by the sender, to each new neighbour by every holder) are never delivered or relayed
/// a second time.
@Suite struct DropContentKeyTests {
    static let organizer = DropSyncTests.organizer

    /// r (raw) - x (mesh relay with a `DropSyncHub` on top) - n (mesh relay). r sends drop and
    /// pass frames, each copy in a fresh frame from a new sender, as another phone would.
    private struct Line {
        let h = MeshHarness()
        let x: MeshTestNode
        let n: MeshTestNode
        let r: InMemoryLinkLayer
        let rToX: LinkID
        let xToN: LinkID
        let hub: DropSyncHub

        init() {
            x = h.makeRelay("x")
            n = h.makeRelay("n")
            r = h.makeRawNode("r")
            rToX = h.network.connect(r, x.link).onA
            h.network.connect(x.link, n.link)
            h.settle()
            xToN = x.link.linkIDs(to: n.link)[0]
            hub = DropSyncHub(
                sender: x.relay, clock: h.clock, scheduler: h.scheduler,
                organizerKey: DropContentKeyTests.organizer.verifyingKey, store: InMemoryDropAccessStore()
            )
            let recorder = x.recorder
            let hub = hub
            x.relay.setFrameHandler { received in
                recorder.record(received)
                hub.receive(received.frame, at: received.receivedAt, link: received.link)
            }
        }

        func send(_ payload: Data, type: MeshFrameType) {
            let header = MeshFrameHeader(
                type: type, ttl: 7, sentAtMillis: h.nowMillis,
                payloadLength: UInt16(payload.count), senderID: SessionID.random()
            )
            r.send(MeshFrame(header: header, payload: payload).encoded(), to: .only(rToX))
            h.settle()
            hub.waitUntilIdle()
        }

        func advance(_ seconds: TimeInterval) {
            h.clock.advance(by: seconds)
            h.scheduler.runDue(advancing: seconds)
            h.settle()
            hub.waitUntilIdle()
        }

        func delivered(_ type: MeshFrameType) -> Int { x.recorder.frames.filter { $0.frame.header.type == type }.count }
        func relayedToN(_ type: MeshFrameType) -> Int {
            x.link.sentFrames(on: xToN).compactMap { try? MeshFrame(decoding: $0) }.filter { $0.header.type == type }.count
        }

        func drop(fireIn lead: TimeInterval, duration: TimeInterval = 10, signedBy sign: (Data) throws -> Data) throws -> Data {
            let now = h.nowMillis
            return try DropCodec.makeDrop(
                id: UInt64.random(in: 1...UInt64.max), sentAtMillis: now, fireAtMillis: now + UInt64(lead * 1000),
                duration: duration, color: DropColor(red: 255, green: 0, blue: 0), effect: .solid, message: "",
                signer: .organizer, keyID: 0, sign: sign
            )
        }
    }

    @Test func aHeldDropCopiedEveryHalfSecondForMoreThan300SecondsNeverReFloods() throws {
        let l = Line()
        let raw = try l.drop(fireIn: 1500) { try Self.organizer.sign($0) }
        l.send(raw, type: .drop)
        #expect(l.delivered(.drop) == 1)
        #expect(l.relayedToN(.drop) == 1)
        #expect(l.hub.currentDrops().count == 1)

        // 700 s of copies, a fresh frame every 0.5 s: past the 300 s of an unverified key.
        for _ in 0..<1400 {
            l.advance(0.5)
            l.send(raw, type: .drop)
        }
        #expect(l.delivered(.drop) == 1)
        #expect(l.relayedToN(.drop) == 1)
        #expect(l.x.relay.counters().duplicates >= 1400)
        #expect(l.hub.counters.accepted == 1)
    }

    @Test func theKeyLastsUntilTheDropEndsAndNotLonger() throws {
        let l = Line()
        let raw = try l.drop(fireIn: 1000, duration: 20) { try Self.organizer.sign($0) }
        l.send(raw, type: .drop)
        let endsAt = l.h.clock.now().addingTimeInterval(1020)
        #expect(l.x.relay.announcementContentExpiry(raw, of: .drop) == endsAt)

        l.advance(1019)
        l.send(raw, type: .drop)
        #expect(l.delivered(.drop) == 1)
        l.advance(2)
        l.send(raw, type: .drop)
        #expect(l.delivered(.drop) == 2) // over: the mesh counts it as new again (the hub calls it late)
    }

    @Test func aVerifiedPassIsHeldUntilItExpires() throws {
        let l = Line()
        let djKey = Curve25519.Signing.PrivateKey()
        let until = l.h.clock.now().addingTimeInterval(2 * 3600)
        let pass = try DropCodec.makePass(
            publicKey: djKey.publicKey.rawRepresentation, validFrom: l.h.clock.now(), validUntil: until,
            artistName: "DJ", credentials: Self.organizer
        )
        l.send(pass, type: .dropPass)
        #expect(l.hub.counters.passesAccepted == 1)
        #expect(l.x.relay.announcementContentExpiry(pass, of: .dropPass)?.timeIntervalSince1970.rounded(.down) == until.timeIntervalSince1970.rounded(.down))

        for _ in 0..<1000 {
            l.advance(0.5)
            l.send(pass, type: .dropPass)
        }
        #expect(l.delivered(.dropPass) == 1)
        #expect(l.relayedToN(.dropPass) == 1)
    }

    @Test func aDropNobodyVerifiedIsHeldOnly300Seconds() throws {
        let l = Line()
        // Signed by someone else: never verifies.
        let other = OrganizerCredentials(code: "not the organizer")
        let raw = try l.drop(fireIn: 1500) { try other.sign($0) }
        l.send(raw, type: .drop)
        #expect(l.hub.counters.badSignature == 1)
        l.advance(299)
        l.send(raw, type: .drop)
        #expect(l.delivered(.drop) == 1)
        l.advance(2)
        l.send(raw, type: .drop)
        #expect(l.delivered(.drop) == 2)
    }

    @Test func keysOfDifferentKindsDoNotCollide() {
        let payload = Data(repeating: 7, count: 120)
        let kinds: [AnnouncementContentKey.Kind] = [.announcement, .drop, .dropPass]
        let keys = Set(kinds.map { AnnouncementContentKey(payload: payload, kind: $0) })
        #expect(keys.count == 3)
        #expect(AnnouncementContentKey(payload: payload) == AnnouncementContentKey(payload: payload, kind: .announcement))
    }

    @Test func theHubAsksTheMeshToHoldWhatItVerified() throws {
        let phone = DropSyncTests.Phone()
        let dj = DropSyncTests.Phone()
        let drop = try dj.hub.sendDrop(
            fireAt: DropSyncTests.start.addingTimeInterval(30), duration: 5, color: DropColor(red: 1, green: 2, blue: 3),
            effect: .solid, message: "", organizer: Self.organizer
        )
        // The sender holds its own drop until it ends.
        let own = try #require(dj.sender.held.first)
        #expect(own.type == .drop)
        #expect(own.until == drop.endsAt)

        phone.hear(dj)
        #expect(phone.sender.held.map(\.type) == [.drop])
        #expect(phone.sender.held.first?.until == drop.endsAt)
    }
}
