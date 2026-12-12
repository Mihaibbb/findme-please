import CryptoKit
import Foundation
import Testing
@testable import FriendFinderKit

/// One test per rule of the verification path of Drop Sync (WIRE_FORMAT §14). Each rule was
/// removed once from the code to see the suite fail (22 removals; the three that survive are
/// guards repeated deeper in the same path: `DropPass.verifies` also checks the signer and key
/// ID, `verifiesOrganizerDrop` the signer, which the hub's lookup and the signature already
/// imply, so no input from the wire can tell them apart).
///
/// Rules, in the order the receiving hub applies them:
///
/// 1. Signature: organizer signature over domain + the whole body (any flipped byte, a missing
///    or foreign domain, another key: refused).
/// 2. Pass signed by the organizer key; a pass signed by any other key is refused.
/// 3. Pass validity: window `validFrom - 120 s ... validUntil`, covering `fireAt`; no pass
///    stored once expired; at most `passValidityRange.upperBound` long.
/// 4. Pass scope: a DJ key signs only drops with signer 1 and its own key ID; never a drop
///    claiming the organizer, never a pass.
/// 5. A DJ key with no pass: its drops wait, and are never shown.
/// 6. DJ-signed drop: signature verified against the pass key.
/// 7. `fireAt` bounds: not later than 1 s after `fireAt`; not more than 3600 s + 120 s ahead (600 s + 120 s for a pass-signed drop);
///    `sentAt` not more than 120 s ahead.
/// 8. Replay: a drop ID already held, a drop already over.
/// 9. Gap of 3 s between drops; at most 16 held (pass drops: 4 per pass, 12 in all, organizer drops first: DropPassCapsTests); so the light never changes faster than 1 Hz.
/// 10. Another organizer key, or none configured: nothing verifies.
/// 11. A clock frame with ttl above 0 is neither answered nor relayed.
@Suite struct DropRulesTests {
    typealias Phone = DropSyncTests.Phone
    static let organizer = DropSyncTests.organizer
    static let other = OrganizerCredentials(code: "an organizer of another event")
    static let start = DropSyncTests.start

    // MARK: Helpers

    static func millis(_ date: Date) -> UInt64 { UInt64((date.timeIntervalSince1970 * 1000).rounded()) }

    /// A drop as bytes. `fireIn`/`sentAgo` are relative to `Self.start`.
    static func drop(
        id: UInt64 = UInt64.random(in: 1...UInt64.max),
        fireIn: TimeInterval = 10,
        sentIn: TimeInterval = 0,
        duration: TimeInterval = 5,
        message: String = "",
        signer: DropEnvelope.Signer = .organizer,
        keyID: UInt64 = 0,
        sign: (Data) throws -> Data
    ) throws -> Data {
        try DropCodec.makeDrop(
            id: id, sentAtMillis: millis(start.addingTimeInterval(sentIn)),
            fireAtMillis: millis(start.addingTimeInterval(fireIn)), duration: duration,
            color: DropColor(red: 9, green: 8, blue: 7), effect: .solid, message: message,
            signer: signer, keyID: keyID, sign: sign
        )
    }

    static func organizerDrop(id: UInt64 = UInt64.random(in: 1...UInt64.max), fireIn: TimeInterval = 10, sentIn: TimeInterval = 0, duration: TimeInterval = 5, message: String = "") throws -> Data {
        try drop(id: id, fireIn: fireIn, sentIn: sentIn, duration: duration, message: message) { try organizer.sign($0) }
    }

    struct DJ {
        let key = Curve25519.Signing.PrivateKey()
        var keyID: UInt64 { DropCodec.keyID(of: key.publicKey.rawRepresentation) }

        func pass(from: TimeInterval = 0, until: TimeInterval = 7200, by credentials: OrganizerCredentials = DropRulesTests.organizer) throws -> Data {
            try DropCodec.makePass(
                publicKey: key.publicKey.rawRepresentation,
                validFrom: DropRulesTests.start.addingTimeInterval(from),
                validUntil: DropRulesTests.start.addingTimeInterval(until),
                artistName: "DJ Test", credentials: credentials
            )
        }

        func drop(id: UInt64 = UInt64.random(in: 1...UInt64.max), fireIn: TimeInterval = 10, sentIn: TimeInterval = 0, duration: TimeInterval = 5, keyID: UInt64? = nil) throws -> Data {
            try DropRulesTests.drop(id: id, fireIn: fireIn, sentIn: sentIn, duration: duration, signer: .pass, keyID: keyID ?? self.keyID) {
                try key.signature(for: $0)
            }
        }
    }

    static func deliver(_ payload: Data, as type: MeshFrameType, to phone: Phone) {
        let header = MeshFrameHeader(
            type: type, ttl: 5, sentAtMillis: 1, payloadLength: UInt16(payload.count), senderID: SessionID(rawValue: 7)
        )
        phone.hub.receive(MeshFrame(header: header, payload: payload), at: phone.clock.now())
        phone.hub.waitUntilIdle()
    }

    static func shown(_ phone: Phone) -> Int { phone.hub.currentDrops().count }

    // MARK: 1. Signature: which bytes

    @Test func everyByteOfTheBodyAndOfTheSignatureIsCovered() throws {
        let raw = try Self.organizerDrop(message: "Salut")
        // Control: the genuine drop is accepted.
        let control = Phone()
        Self.deliver(raw, as: .drop, to: control)
        #expect(Self.shown(control) == 1)

        for index in 0..<raw.count {
            var flipped = raw
            flipped[index] ^= 0x01
            let phone = Phone()
            Self.deliver(flipped, as: .drop, to: phone)
            #expect(Self.shown(phone) == 0, "a drop with byte \(index) changed was accepted")
        }
    }

    @Test func theSignatureIsOverTheDropDomainPlusTheBody() throws {
        let bare = try Self.drop { try Self.organizer.sign(Data($0.dropFirst(DropCodec.dropDomain.count))) }
        let wrongDomain = try Self.drop { try Self.organizer.sign(DropCodec.passDomain + $0.dropFirst(DropCodec.dropDomain.count)) }
        let announcementDomain = try Self.drop { try Self.organizer.sign(Data("friendfinder/v1/announcement".utf8) + $0.dropFirst(DropCodec.dropDomain.count)) }
        let right = try Self.drop { try Self.organizer.sign($0) }
        for (name, raw) in [("no domain", bare), ("pass domain", wrongDomain), ("announcement domain", announcementDomain)] {
            let phone = Phone()
            Self.deliver(raw, as: .drop, to: phone)
            #expect(Self.shown(phone) == 0, "\(name) was accepted")
            #expect(phone.hub.counters.badSignature == 1)
        }
        let phone = Phone()
        Self.deliver(right, as: .drop, to: phone)
        #expect(Self.shown(phone) == 1)
    }

    // MARK: 2. Pass signed by the organizer

    @Test func aPassSignedByAnotherKeyIsNeverStored() throws {
        let dj = DJ()
        let forged = try dj.pass(by: Self.other)
        let phone = Phone()
        Self.deliver(forged, as: .dropPass, to: phone)
        #expect(phone.hub.counters.passesAccepted == 0)
        #expect(phone.hub.counters.malformed == 1)
        // Its drops therefore wait forever.
        Self.deliver(try dj.drop(), as: .drop, to: phone)
        #expect(Self.shown(phone) == 0)
        #expect(phone.hub.counters.waitingForPass == 1)
    }

    @Test func aDJCannotMintItsOwnPass() throws {
        // The DJ key signs a pass for itself instead of the organizer.
        let dj = DJ()
        let body = try dj.pass()
        var selfSigned = Data(body.dropLast(DropCodec.signatureSize))
        let signature = try dj.key.signature(for: DropCodec.passDomain + selfSigned)
        selfSigned.append(signature)
        let phone = Phone()
        Self.deliver(selfSigned, as: .dropPass, to: phone)
        #expect(phone.hub.counters.passesAccepted == 0)
    }

    // MARK: 3. Pass validity window

    @Test func aPassOnlyCoversItsWindow() throws {
        let dj = DJ()
        // Pass drops may be scheduled 600 s (+ 120 s tolerance) ahead at most (DECISIONS 76).
        let pass = try dj.pass(from: 100, until: 600)
        let cases: [(fireIn: TimeInterval, accepted: Bool)] = [
            (300, true),
            (600 - 5, true),
            (600 + 5, false), // after validUntil
            (900, false),
        ]
        for (fireIn, accepted) in cases {
            let phone = Phone()
            Self.deliver(pass, as: .dropPass, to: phone)
            Self.deliver(try dj.drop(fireIn: fireIn), as: .drop, to: phone)
            #expect(Self.shown(phone) == (accepted ? 1 : 0), "fireIn \(fireIn)")
        }
        // The lower edge, with a pass that starts later: fireAt before validFrom - 120 s is refused.
        let late = try dj.pass(from: 500, until: 700)
        let phone = Phone()
        Self.deliver(late, as: .dropPass, to: phone)
        Self.deliver(try dj.drop(fireIn: 300), as: .drop, to: phone)
        #expect(Self.shown(phone) == 0)
        Self.deliver(try dj.drop(fireIn: 450), as: .drop, to: phone)
        #expect(Self.shown(phone) == 1)
    }

    @Test func anExpiredPassIsNotStored() throws {
        let dj = DJ()
        let pass = try dj.pass(from: -7200, until: -10)
        let phone = Phone()
        Self.deliver(pass, as: .dropPass, to: phone)
        #expect(phone.hub.counters.passesAccepted == 0)
        Self.deliver(try dj.drop(fireIn: 10), as: .drop, to: phone)
        #expect(Self.shown(phone) == 0)
    }

    @Test func aShorterCopyOfAPassNeverReplacesTheLongerOne() throws {
        let dj = DJ()
        let phone = Phone()
        Self.deliver(try dj.pass(from: 0, until: 7200), as: .dropPass, to: phone)
        // An older, shorter pass of the same key (signed by the organizer once) comes later.
        Self.deliver(try dj.pass(from: 0, until: 600), as: .dropPass, to: phone)
        #expect(phone.hub.counters.passesAccepted == 1)
        Self.deliver(try dj.drop(fireIn: 500), as: .drop, to: phone)
        #expect(Self.shown(phone) == 1)
    }

    @Test func aPassLongerThanTheMaximumIsRefused() throws {
        let dj = DJ()
        let tooLong = try dj.pass(from: 0, until: DropRules.passValidityRange.upperBound + 3600)
        let phone = Phone()
        Self.deliver(tooLong, as: .dropPass, to: phone)
        #expect(phone.hub.counters.passesAccepted == 0)
        let longest = try dj.pass(from: 0, until: DropRules.passValidityRange.upperBound)
        Self.deliver(longest, as: .dropPass, to: phone)
        #expect(phone.hub.counters.passesAccepted == 1)
    }

    // MARK: 4. Pass scope

    @Test func aDJKeyCannotSignAsTheOrganizer() throws {
        let dj = DJ()
        let phone = Phone()
        Self.deliver(try dj.pass(), as: .dropPass, to: phone)
        let claimingOrganizer = try Self.drop(signer: .organizer, keyID: 0) { try dj.key.signature(for: $0) }
        Self.deliver(claimingOrganizer, as: .drop, to: phone)
        #expect(Self.shown(phone) == 0)
        #expect(phone.hub.counters.badSignature == 1)
    }

    @Test func theOrganizerKeyDoesNotSignInsideAPassDrop() throws {
        // signer 1 with a held pass's key ID, but signed by the organizer key: not the pass key.
        let dj = DJ()
        let phone = Phone()
        Self.deliver(try dj.pass(), as: .dropPass, to: phone)
        let raw = try Self.drop(signer: .pass, keyID: dj.keyID) { try Self.organizer.sign($0) }
        Self.deliver(raw, as: .drop, to: phone)
        #expect(Self.shown(phone) == 0)
    }

    @Test func aPassOnlyVouchesForItsOwnKeyID() throws {
        let a = DJ()
        let b = DJ()
        let phone = Phone()
        Self.deliver(try a.pass(), as: .dropPass, to: phone)
        // B's drop, signed with B's key, but no pass for B: waits. A's pass does not cover it.
        Self.deliver(try b.drop(), as: .drop, to: phone)
        #expect(Self.shown(phone) == 0)
        #expect(phone.hub.counters.waitingForPass == 1)
        // A drop signed with A's key under B's key ID: no pass of that ID: waits.
        Self.deliver(try a.drop(keyID: b.keyID), as: .drop, to: phone)
        #expect(Self.shown(phone) == 0)
        // And with A's own key ID: accepted.
        Self.deliver(try a.drop(), as: .drop, to: phone)
        #expect(Self.shown(phone) == 1)
    }

    @Test func anOrganizerDropMustCarryKeyIDZero() throws {
        let raw = try Self.drop(signer: .organizer, keyID: 5) { try Self.organizer.sign($0) }
        #expect(DropCodec.decodeDrop(raw) == nil)
    }

    // MARK: 5 and 6. A DJ key without a pass; the DJ signature

    @Test func aDJKeyWithoutAPassIsNeverShown() throws {
        let stranger = DJ()
        let phone = Phone()
        for _ in 0..<5 { Self.deliver(try stranger.drop(), as: .drop, to: phone) }
        #expect(Self.shown(phone) == 0)
        #expect(phone.hub.counters.accepted == 0)
        #expect(phone.hub.counters.waitingForPass == 5)
    }

    @Test func aDropClaimingAHeldPassButSignedByAnotherKeyIsRefused() throws {
        let dj = DJ()
        let attacker = DJ()
        let phone = Phone()
        Self.deliver(try dj.pass(), as: .dropPass, to: phone) // passes travel in the clear
        let forged = try Self.drop(signer: .pass, keyID: dj.keyID) { try attacker.key.signature(for: $0) }
        Self.deliver(forged, as: .drop, to: phone)
        #expect(Self.shown(phone) == 0)
        #expect(phone.hub.counters.badSignature == 1)
        // The real DJ is accepted.
        Self.deliver(try dj.drop(), as: .drop, to: phone)
        #expect(Self.shown(phone) == 1)
    }

    @Test func aDropWaitingForItsPassIsShownWhenThePassArrives() throws {
        let dj = DJ()
        let phone = Phone()
        Self.deliver(try dj.drop(), as: .drop, to: phone)
        #expect(Self.shown(phone) == 0)
        Self.deliver(try dj.pass(), as: .dropPass, to: phone)
        #expect(Self.shown(phone) == 1)
    }

    // MARK: 7. Bounds of fireAt and sentAt

    @Test func aDropTooFarAheadIsRefused() throws {
        let phone = Phone()
        let limit = DropRules.maximumLead + DropCodec.clockTolerance
        Self.deliver(try Self.organizerDrop(fireIn: limit + 5), as: .drop, to: phone)
        #expect(Self.shown(phone) == 0)
        #expect(phone.hub.counters.tooEarly == 1)
        Self.deliver(try Self.organizerDrop(fireIn: limit - 5), as: .drop, to: phone)
        #expect(Self.shown(phone) == 1)
    }

    @Test func aDropSignedInTheFutureIsRefused() throws {
        let phone = Phone()
        Self.deliver(try Self.organizerDrop(fireIn: 60, sentIn: DropCodec.clockTolerance + 10), as: .drop, to: phone)
        #expect(Self.shown(phone) == 0)
        #expect(phone.hub.counters.tooEarly == 1)
        Self.deliver(try Self.organizerDrop(fireIn: 60, sentIn: DropCodec.clockTolerance - 10), as: .drop, to: phone)
        #expect(Self.shown(phone) == 1)
    }

    @Test func aDropMoreThanOneSecondLateIsRefusedAndOneWithinTheGraceIsKept() throws {
        let raw = try Self.organizerDrop(fireIn: 5, duration: 20)
        let late = Phone(clock: ManualWallClock(Self.start.addingTimeInterval(5 + DropRules.lateGrace + 0.2)))
        Self.deliver(raw, as: .drop, to: late)
        #expect(Self.shown(late) == 0)
        #expect(late.hub.counters.late == 1)
        let inGrace = Phone(clock: ManualWallClock(Self.start.addingTimeInterval(5 + DropRules.lateGrace - 0.2)))
        Self.deliver(raw, as: .drop, to: inGrace)
        #expect(Self.shown(inGrace) == 1)
    }

    // MARK: 8. Replay

    @Test func theSameDropTwiceIsHeldOnce() throws {
        let raw = try Self.organizerDrop(id: 77)
        let phone = Phone()
        Self.deliver(raw, as: .drop, to: phone)
        Self.deliver(raw, as: .drop, to: phone)
        #expect(Self.shown(phone) == 1)
        #expect(phone.hub.counters.accepted == 1)
        #expect(phone.hub.counters.duplicates == 1)
    }

    @Test func aDropReplayedAfterItEndedIsNotShownAgain() throws {
        let raw = try Self.organizerDrop(fireIn: 10, duration: 5)
        let phone = Phone()
        Self.deliver(raw, as: .drop, to: phone)
        phone.clock.advance(by: 30)
        phone.scheduler.runDue(advancing: 30)
        phone.hub.waitUntilIdle()
        #expect(Self.shown(phone) == 0)
        Self.deliver(raw, as: .drop, to: phone) // the attacker records it and plays it back
        #expect(Self.shown(phone) == 0)
        #expect(phone.hub.counters.late == 1)
        #expect(phone.hub.counters.accepted == 1)
    }

    // MARK: 9. Gap, room, and the light never changes faster than 1 Hz

    @Test func dropsCloserThanTheGapAreRefusedOnReceiving() throws {
        let phone = Phone()
        Self.deliver(try Self.organizerDrop(fireIn: 10, duration: 2), as: .drop, to: phone) // 10...12
        Self.deliver(try Self.organizerDrop(fireIn: 14, duration: 2), as: .drop, to: phone) // gap 2 s
        #expect(Self.shown(phone) == 1)
        #expect(phone.hub.counters.tooClose == 1)
        Self.deliver(try Self.organizerDrop(fireIn: 8, duration: 5), as: .drop, to: phone) // overlaps
        #expect(phone.hub.counters.tooClose == 2)
        Self.deliver(try Self.organizerDrop(fireIn: 15, duration: 2), as: .drop, to: phone) // gap 3 s
        #expect(Self.shown(phone) == 2)
    }

    @Test func atMost16DropsAreHeld() throws {
        let phone = Phone()
        for index in 0..<20 {
            Self.deliver(try Self.organizerDrop(fireIn: 10 + Double(index) * 10, duration: 5), as: .drop, to: phone)
        }
        #expect(Self.shown(phone) == DropSyncHub.maxHeld)
        #expect(phone.hub.counters.full == 4)
    }

    @Test func noSequenceOfAcceptedDropsChangesTheLightFasterThanOnceASecond() throws {
        // An attacker with a valid signing key (or a bug) sends drops at random times and lengths.
        var generator = SystemRandomNumberGenerator()
        let phone = Phone()
        for _ in 0..<300 {
            let fireIn = Double.random(in: 3...200, using: &generator)
            let duration = Double.random(in: 1...6, using: &generator)
            Self.deliver(try Self.organizerDrop(fireIn: fireIn, duration: duration), as: .drop, to: phone)
        }
        let drops = phone.hub.currentDrops().sorted { $0.fireAt < $1.fireAt }
        #expect(drops.count >= 2)
        let changes = drops.flatMap { [$0.fireAt, $0.endsAt] }.sorted()
        let shortest = zip(changes, changes.dropFirst()).map { $1.timeIntervalSince($0) }.min() ?? .infinity
        #expect(shortest >= 1 - 1e-6)
        #expect(1 / shortest <= DropRules.maximumChangesPerSecond)
    }

    @Test func theRulesThemselvesAllowAtMostOneChangePerSecond() {
        #expect(DropRules.maximumChangesPerSecond <= 3)
        #expect(DropRules.maximumChangesPerSecond == 1 / min(DropRules.durationRange.lowerBound, DropRules.minimumGap))
        #expect(Set(DropEffect.allCases) == [.solid, .slowFade])
    }

    @Test func aDropShorterThanOneSecondOrWithAnUnknownEffectIsRefused() throws {
        // Hand-built bytes, signed by the organizer: the codec still refuses them.
        func raw(durationMillis: UInt16, effect: UInt8) throws -> Data {
            var body = Data([1])
            body.append(UInt64(5).bigEndianBytes)
            body.append(Self.millis(Self.start).bigEndianBytes)
            body.append(Self.millis(Self.start.addingTimeInterval(10)).bigEndianBytes)
            body.append(contentsOf: [UInt8(durationMillis >> 8), UInt8(durationMillis & 0xff), 1, 2, 3, effect, 0])
            body.append(UInt64(0).bigEndianBytes)
            body.append(0) // no message
            return body + (try Self.organizer.sign(DropCodec.dropDomain + body))
        }
        #expect(DropCodec.decodeDrop(try raw(durationMillis: 1000, effect: 0)) != nil) // control
        #expect(DropCodec.decodeDrop(try raw(durationMillis: 200, effect: 0)) == nil)
        #expect(DropCodec.decodeDrop(try raw(durationMillis: 999, effect: 0)) == nil)
        #expect(DropCodec.decodeDrop(try raw(durationMillis: 30001, effect: 0)) == nil)
        #expect(DropCodec.decodeDrop(try raw(durationMillis: 5000, effect: 2)) == nil) // there is no strobe effect
    }

    @Test func theMessageIsCappedAndCleanedOfControlAndDirectionMarks() throws {
        let raw = try Self.organizerDrop(message: "A\u{202E}B\nC")
        #expect(DropCodec.decodeDrop(raw)?.message == "ABC")
        let toolong = String(repeating: "a", count: DropRules.maxMessageBytes + 1)
        #expect(throws: DropError.messageTooLong) { try Self.organizerDrop(message: toolong) }
    }

    // MARK: 10. Another organizer key, or none

    @Test func aDropOfAnotherOrganizerIsRefused() throws {
        let phone = Phone()
        let foreign = try Self.drop { try Self.other.sign($0) }
        Self.deliver(foreign, as: .drop, to: phone)
        #expect(Self.shown(phone) == 0)
        #expect(phone.hub.counters.badSignature == 1)
        // A DJ pass of that organizer is no use either.
        let dj = DJ()
        Self.deliver(try dj.pass(by: Self.other), as: .dropPass, to: phone)
        Self.deliver(try dj.drop(), as: .drop, to: phone)
        #expect(Self.shown(phone) == 0)
    }

    @Test func aPhoneWithoutAnOrganizerKeyShowsNothing() throws {
        let phone = Phone(organizerKey: nil)
        Self.deliver(try Self.organizerDrop(), as: .drop, to: phone)
        let dj = DJ()
        Self.deliver(try dj.pass(), as: .dropPass, to: phone)
        Self.deliver(try dj.drop(), as: .drop, to: phone)
        #expect(Self.shown(phone) == 0)
        #expect(phone.hub.counters.accepted == 0)
    }

    // MARK: Sending side

    @Test func aDJWithAnExpiredOrNonCoveringPassCannotSend() throws {
        let code = try Phone().hub.makePass(artistName: "X", validFor: 600, organizer: Self.organizer)
        let dj = Phone()
        #expect(dj.hub.unlock(code: code))
        // fireAt after the pass expires: not covered.
        #expect(throws: DropError.notAllowed) {
            try dj.hub.sendDrop(
                fireAt: Self.start.addingTimeInterval(600 + 5), duration: 5, color: DropColor(red: 0, green: 0, blue: 0),
                effect: .solid, message: "", organizer: nil
            )
        }
        // The pass has expired by the clock.
        dj.clock.advance(by: 700)
        #expect(throws: DropError.notAllowed) {
            try dj.hub.sendDrop(
                fireAt: dj.clock.now().addingTimeInterval(10), duration: 5, color: DropColor(red: 0, green: 0, blue: 0),
                effect: .solid, message: "", organizer: nil
            )
        }
    }

    @Test func onlyTheOrganizerMakesPassesAndOnlyWithinTheRange() throws {
        let phone = Phone()
        #expect(throws: DropError.notAllowed) { try phone.hub.makePass(artistName: "X", validFor: 3600, organizer: nil) }
        #expect(throws: DropError.invalidPass) {
            try phone.hub.makePass(artistName: "X", validFor: DropRules.passValidityRange.upperBound + 1, organizer: Self.organizer)
        }
        #expect(throws: DropError.invalidPass) {
            try phone.hub.makePass(artistName: "X", validFor: DropRules.passValidityRange.lowerBound - 1, organizer: Self.organizer)
        }
        #expect(throws: DropError.noOrganizerKey) {
            try Phone(organizerKey: nil).hub.makePass(artistName: "X", validFor: 3600, organizer: Self.organizer)
        }
    }

    @Test func aCodeWhoseKeyDoesNotMatchItsPassOrHasExpiredDoesNotUnlock() throws {
        let dj = DJ()
        let pass = try dj.pass()
        // The pass of one key, the seed of another.
        let wrongSeed = DropCodec.makeCode(seed: Curve25519.Signing.PrivateKey().rawRepresentation, pass: pass)
        #expect(!Phone().hub.unlock(code: wrongSeed))
        let good = DropCodec.makeCode(seed: dj.key.rawRepresentation, pass: pass)
        #expect(Phone().hub.unlock(code: good))
        // Expired.
        let old = try dj.pass(from: -7200, until: -10)
        #expect(!Phone().hub.unlock(code: DropCodec.makeCode(seed: dj.key.rawRepresentation, pass: old)))
        #expect(!Phone().hub.unlock(code: "ffdj1:not base64 !!"))
    }

    // MARK: 11. Clock frames are link-local

    @Test func aClockFrameIsNeverRelayedByTheMesh() throws {
        let h = MeshHarness()
        let x = h.makeRelay("x")
        let n = h.makeRelay("n")
        let r = h.makeRawNode("r")
        let rToX = h.network.connect(r, x.link).onA
        h.network.connect(x.link, n.link)
        h.settle()
        let xToN = x.link.linkIDs(to: n.link)[0]

        let payload = TimeSyncMessage(kind: .request, requestID: 1, t1: 5).encoded()
        for ttl: UInt8 in [0, 1, 5, 7] {
            let header = MeshFrameHeader(
                type: .timeSync, ttl: ttl, sentAtMillis: h.nowMillis, payloadLength: UInt16(payload.count), senderID: SessionID.random()
            )
            r.send(MeshFrame(header: header, payload: payload).encoded(), to: .only(rToX))
            h.settle()
        }
        let relayed = x.link.sentFrames(on: xToN).compactMap { try? MeshFrame(decoding: $0) }.filter { $0.header.type == .timeSync }
        #expect(relayed.isEmpty)

        // Control: a drop frame is relayed.
        let raw = try Self.organizerDrop()
        let header = MeshFrameHeader(
            type: .drop, ttl: 7, sentAtMillis: h.nowMillis, payloadLength: UInt16(raw.count), senderID: SessionID.random()
        )
        r.send(MeshFrame(header: header, payload: raw).encoded(), to: .only(rToX))
        h.settle()
        let drops = x.link.sentFrames(on: xToN).compactMap { try? MeshFrame(decoding: $0) }.filter { $0.header.type == .drop }
        #expect(drops.count == 1)
    }
}
