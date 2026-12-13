import CryptoKit
import Foundation
import Testing
@testable import FriendFinderKit

/// Records what a `DropSyncHub` sends.
final class RecordingDropSender: DropFrameSender, @unchecked Sendable {
    private let lock = NSLock()
    private var sent: [(frame: MeshFrame, target: LinkTarget)] = []
    private var nextMillis: UInt64 = 1

    var frames: [(frame: MeshFrame, target: LinkTarget)] {
        lock.lock()
        defer { lock.unlock() }
        return sent
    }

    func makeDropHeader(type: MeshFrameType, payloadLength: Int) -> MeshFrameHeader {
        lock.lock()
        defer { lock.unlock() }
        nextMillis += 1
        return MeshFrameHeader(
            type: type, ttl: 7, sentAtMillis: nextMillis,
            payloadLength: UInt16(payloadLength), senderID: SessionID(rawValue: 0xD0D0)
        )
    }

    func sendDropFrame(_ frame: MeshFrame, to target: LinkTarget) {
        lock.lock()
        sent.append((frame, target))
        lock.unlock()
    }

    /// What `neighbourCount()` answers; one neighbour unless a test says more.
    var neighbours: Int {
        get { lock.lock(); defer { lock.unlock() }; return neighbourTotal }
        set { lock.lock(); neighbourTotal = newValue; lock.unlock() }
    }

    private var neighbourTotal = 1

    func neighbourCount() -> Int { neighbours }

    /// What the hub asked the mesh to hold as seen: type, payload, until.
    var held: [(type: MeshFrameType, payload: Data, until: Date)] {
        lock.lock()
        defer { lock.unlock() }
        return heldContent
    }

    private var heldContent: [(type: MeshFrameType, payload: Data, until: Date)] = []

    func holdSignedContent(_ payload: Data, of type: MeshFrameType, until: Date) {
        lock.lock()
        heldContent.append((type, payload, until))
        lock.unlock()
    }
}

final class InMemoryDropAccessStore: DropAccessStore, @unchecked Sendable {
    private let lock = NSLock()
    private var code: String?

    func loadCode() -> String? {
        lock.lock()
        defer { lock.unlock() }
        return code
    }

    func saveCode(_ code: String?) {
        lock.lock()
        self.code = code
        lock.unlock()
    }
}

@Suite struct DropSyncTests {
    static let organizer = OrganizerCredentials(code: "drop sync test organizer code")
    static let start = Date(timeIntervalSince1970: 1_797_076_800)

    struct Phone {
        let hub: DropSyncHub
        let sender = RecordingDropSender()
        let clock: ManualWallClock
        let scheduler = ManualMeshScheduler()
        let store = InMemoryDropAccessStore()

        init(clock: ManualWallClock = ManualWallClock(DropSyncTests.start), organizerKey: OrganizerPublicKey? = DropSyncTests.organizer.verifyingKey) {
            self.clock = clock
            hub = DropSyncHub(sender: sender, clock: clock, scheduler: scheduler, organizerKey: organizerKey, store: store)
        }

        /// Hands every frame `other` sent to this phone.
        func hear(_ other: Phone) {
            for (frame, _) in other.sender.frames {
                hub.receive(frame, at: clock.now())
            }
            hub.waitUntilIdle()
        }
    }

    // MARK: - Codec

    @Test func colourParsesHex() {
        #expect(DropColor(hex: "#FF8800") == DropColor(red: 0xFF, green: 0x88, blue: 0x00))
        #expect(DropColor(hex: "00ff7f")?.hex == "#00FF7F")
        #expect(DropColor(hex: "#FFF") == nil)
        #expect(DropColor(hex: "#GG0000") == nil)
    }

    @Test func organizerDropRoundTripsAndVerifies() throws {
        let raw = try DropCodec.makeDrop(
            id: 42, sentAtMillis: 1_000, fireAtMillis: 11_000, duration: 5,
            color: DropColor(red: 1, green: 2, blue: 3), effect: .slowFade, message: "  Salut\n ",
            signer: .organizer, keyID: 0, sign: { try Self.organizer.sign($0) }
        )
        #expect(raw.count == DropCodec.minDropSize + 5)
        let envelope = try #require(DropCodec.decodeDrop(raw))
        #expect(envelope.id == 42)
        #expect(envelope.fireAtMillis == 11_000)
        #expect(envelope.durationMillis == 5_000)
        #expect(envelope.effect == .slowFade)
        #expect(envelope.message == "Salut")
        #expect(DropCodec.verifiesOrganizerDrop(envelope, key: Self.organizer.verifyingKey))

        var tampered = raw
        tampered[27] ^= 0xFF // red channel
        let forged = try #require(DropCodec.decodeDrop(tampered))
        #expect(!DropCodec.verifiesOrganizerDrop(forged, key: Self.organizer.verifyingKey))
    }

    @Test func dropFitsInAFrame() throws {
        let raw = try DropCodec.makeDrop(
            id: 1, sentAtMillis: 1, fireAtMillis: 2, duration: 30,
            color: DropColor(red: 0, green: 0, blue: 0), effect: .solid,
            message: String(repeating: "a", count: DropRules.maxMessageBytes),
            signer: .pass, keyID: 7, sign: { try Self.organizer.sign($0) }
        )
        #expect(MeshFrameHeader.encodedSize + raw.count <= MeshFrame.maxEncodedSize)
        #expect(MeshFrameHeader.encodedSize + DropCodec.maxPassSize <= MeshFrame.maxEncodedSize)
    }

    @Test func rejectsBadDurationAndLongMessage() {
        #expect(throws: DropError.invalidDuration) {
            try DropCodec.makeDrop(
                id: 1, sentAtMillis: 1, fireAtMillis: 2, duration: 31, color: DropColor(red: 0, green: 0, blue: 0),
                effect: .solid, message: "", signer: .organizer, keyID: 0, sign: { try Self.organizer.sign($0) }
            )
        }
        #expect(throws: DropError.messageTooLong) {
            try DropCodec.makeDrop(
                id: 1, sentAtMillis: 1, fireAtMillis: 2, duration: 5, color: DropColor(red: 0, green: 0, blue: 0),
                effect: .solid, message: String(repeating: "ă", count: 21), signer: .organizer, keyID: 0,
                sign: { try Self.organizer.sign($0) }
            )
        }
    }

    // MARK: - Hub

    @Test func organizerDropReachesAnotherPhone() throws {
        let dj = Phone()
        let crowd = Phone()
        let drop = try dj.hub.sendDrop(
            fireAt: Self.start.addingTimeInterval(10), duration: 5, color: DropColor(red: 255, green: 0, blue: 0),
            effect: .solid, message: "", organizer: Self.organizer
        )
        #expect(drop.signer == .organizer)
        #expect(dj.hub.currentDrops() == [drop])
        #expect(dj.sender.frames.count == 1)

        crowd.hear(dj)
        #expect(crowd.hub.currentDrops().map(\.id) == [drop.id])
        #expect(crowd.hub.currentDrops().first?.fireAt == drop.fireAt)
    }

    @Test func copiesGoOutWithinOneAndAHalfSeconds() throws {
        let dj = Phone()
        _ = try dj.hub.sendDrop(
            fireAt: Self.start.addingTimeInterval(10), duration: 5, color: DropColor(red: 0, green: 0, blue: 255),
            effect: .solid, message: "", organizer: Self.organizer
        )
        dj.scheduler.runDue(advancing: 2)
        dj.hub.waitUntilIdle()
        #expect(dj.sender.frames.count == 3)
    }

    @Test func nobodyElseMayDrop() {
        let phone = Phone()
        #expect(throws: DropError.notAllowed) {
            try phone.hub.sendDrop(
                fireAt: Self.start.addingTimeInterval(10), duration: 5, color: DropColor(red: 0, green: 0, blue: 0),
                effect: .solid, message: "", organizer: nil
            )
        }
    }

    @Test func djWithAPassDropsAndTheCrowdVerifiesIt() throws {
        let organizerPhone = Phone()
        let code = try organizerPhone.hub.makePass(artistName: "DJ Nibiru", validFor: 3600, organizer: Self.organizer)
        #expect(code.hasPrefix("ffdj1:"))

        let dj = Phone()
        #expect(dj.hub.unlock(code: code))
        #expect(dj.store.loadCode() == code)
        let drop = try dj.hub.sendDrop(
            fireAt: Self.start.addingTimeInterval(10), duration: 8, color: DropColor(red: 0, green: 255, blue: 0),
            effect: .slowFade, message: "Acum!", organizer: nil
        )
        #expect(drop.signer == .artist(name: "DJ Nibiru"))
        #expect(dj.sender.frames.map(\.frame.header.type) == [.dropPass, .drop])

        let crowd = Phone()
        crowd.hear(dj)
        #expect(crowd.hub.currentDrops().map(\.id) == [drop.id])
        #expect(crowd.hub.currentDrops().first?.message == "Acum!")
    }

    @Test func aDropWaitsForItsPass() throws {
        let code = try Phone().hub.makePass(artistName: "Artist", validFor: 3600, organizer: Self.organizer)
        let dj = Phone()
        #expect(dj.hub.unlock(code: code))
        _ = try dj.hub.sendDrop(
            fireAt: Self.start.addingTimeInterval(10), duration: 5, color: DropColor(red: 9, green: 9, blue: 9),
            effect: .solid, message: "", organizer: nil
        )
        let frames = dj.sender.frames.map(\.frame)
        let crowd = Phone()
        crowd.hub.receive(frames[1], at: Self.start) // the drop first
        crowd.hub.waitUntilIdle()
        #expect(crowd.hub.currentDrops().isEmpty)
        #expect(crowd.hub.counters.waitingForPass == 1)
        crowd.hub.receive(frames[0], at: Self.start) // then its pass
        crowd.hub.waitUntilIdle()
        #expect(crowd.hub.currentDrops().count == 1)
    }

    @Test func aPassFromAnotherOrganizerDoesNotUnlock() throws {
        let other = OrganizerCredentials(code: "someone else")
        let code = try Phone(organizerKey: other.verifyingKey).hub.makePass(artistName: "X", validFor: 3600, organizer: other)
        #expect(!Phone().hub.unlock(code: code))
    }

    @Test func aLateDropIsSkipped() throws {
        let dj = Phone()
        _ = try dj.hub.sendDrop(
            fireAt: Self.start.addingTimeInterval(5), duration: 5, color: DropColor(red: 1, green: 1, blue: 1),
            effect: .solid, message: "", organizer: Self.organizer
        )
        let crowd = Phone(clock: ManualWallClock(Self.start.addingTimeInterval(6.2)))
        crowd.hear(dj)
        #expect(crowd.hub.currentDrops().isEmpty)
        #expect(crowd.hub.counters.late == 1)

        // Within the 1 s grace it still counts: it lights up for what is left.
        let onTime = Phone(clock: ManualWallClock(Self.start.addingTimeInterval(5.8)))
        onTime.hear(dj)
        #expect(onTime.hub.currentDrops().count == 1)
    }

    @Test func dropsKeepAGapSoTheyCannotFlash() throws {
        let dj = Phone()
        _ = try dj.hub.sendDrop(
            fireAt: Self.start.addingTimeInterval(10), duration: 2, color: DropColor(red: 1, green: 1, blue: 1),
            effect: .solid, message: "", organizer: Self.organizer
        )
        #expect(throws: DropError.tooClose) {
            try dj.hub.sendDrop(
                fireAt: Self.start.addingTimeInterval(13), duration: 2, color: DropColor(red: 2, green: 2, blue: 2),
                effect: .solid, message: "", organizer: Self.organizer
            )
        }
        _ = try dj.hub.sendDrop(
            fireAt: Self.start.addingTimeInterval(15), duration: 2, color: DropColor(red: 3, green: 3, blue: 3),
            effect: .solid, message: "", organizer: Self.organizer
        )
        #expect(dj.hub.currentDrops().count == 2)
    }

    @Test func leadTimeIsChecked() {
        let dj = Phone()
        #expect(throws: DropError.invalidTime) {
            try dj.hub.sendDrop(
                fireAt: Self.start.addingTimeInterval(1), duration: 5, color: DropColor(red: 0, green: 0, blue: 0),
                effect: .solid, message: "", organizer: Self.organizer
            )
        }
        #expect(throws: DropError.invalidTime) {
            try dj.hub.sendDrop(
                fireAt: Self.start.addingTimeInterval(DropRules.maximumLead + 10), duration: 5,
                color: DropColor(red: 0, green: 0, blue: 0), effect: .solid, message: "", organizer: Self.organizer
            )
        }
    }

    @Test func aDropLeavesTheListWhenItEnds() throws {
        let dj = Phone()
        _ = try dj.hub.sendDrop(
            fireAt: Self.start.addingTimeInterval(3), duration: 2, color: DropColor(red: 0, green: 0, blue: 0),
            effect: .solid, message: "", organizer: Self.organizer
        )
        dj.clock.advance(by: 6)
        dj.scheduler.runDue(advancing: 6)
        dj.hub.waitUntilIdle()
        #expect(dj.hub.currentDrops().isEmpty)
    }

    @Test func newNeighboursGetDropsThatHaveNotFired() throws {
        let dj = Phone()
        _ = try dj.hub.sendDrop(
            fireAt: Self.start.addingTimeInterval(30), duration: 5, color: DropColor(red: 0, green: 0, blue: 0),
            effect: .solid, message: "", organizer: Self.organizer
        )
        let link = LinkID(rawValue: "late-arrival")
        dj.hub.neighbourReady(link)
        dj.hub.waitUntilIdle()
        #expect(dj.sender.frames.last?.target == .only(link))
    }

    @Test func aPassIsOfferedToANewLinkOnceAndNeverBackToTheLinkThatSentIt() throws {
        let phone = Phone()
        let key = Curve25519.Signing.PrivateKey()
        let pass = try DropCodec.makePass(
            publicKey: key.publicKey.rawRepresentation, validFrom: Self.start,
            validUntil: Self.start.addingTimeInterval(3600), artistName: "DJ", credentials: Self.organizer
        )
        let header = MeshFrameHeader(type: .dropPass, ttl: 5, sentAtMillis: 1, payloadLength: UInt16(pass.count), senderID: SessionID(rawValue: 7))
        let from = LinkID(rawValue: "upstream")
        phone.hub.receive(MeshFrame(header: header, payload: pass), at: Self.start, link: from)
        phone.hub.waitUntilIdle()

        let fresh = LinkID(rawValue: "fresh")
        phone.hub.neighbourReady(fresh)
        phone.hub.neighbourReady(fresh)
        phone.hub.neighbourReady(from)
        phone.hub.waitUntilIdle()
        let offered = phone.sender.frames.filter { $0.frame.header.type == .dropPass }
        #expect(offered.count == 1)
        #expect(offered.first?.target == .only(fresh))

        // Past its validity nothing is offered.
        phone.clock.advance(by: 3700)
        phone.hub.neighbourReady(LinkID(rawValue: "too late"))
        phone.hub.waitUntilIdle()
        #expect(phone.sender.frames.filter { $0.frame.header.type == .dropPass }.count == 1)
    }
}
