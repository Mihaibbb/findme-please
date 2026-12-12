import Foundation
import Testing
@testable import FriendFinderKit

private let alice = FriendID(rawValue: 0x0000_0000_0000_00A1)
private let bob = FriendID(rawValue: 0x0000_0000_0000_00B2)
private let t0 = Date(timeIntervalSince1970: 1_797_076_800)

private func token(_ count: Int, salt: Int = 0) -> Data {
    Data((0..<count).map { UInt8(truncatingIfNeeded: $0 &* 13 &+ salt) })
}

/// A valid offer packet, part 1 of 3, with a 10-byte slice: the bytes, field by field.
private let offerHex =
    "01" + "00000000000000a1" + "00000000000000b2" + "01" + "00" + "deadbeef" + "13" + "0a" +
    "00010203040506070809"

@Suite struct PrecisionPacketTests {
    // MARK: Round trips

    @Test func offerVector() throws {
        let packet = try PrecisionPacket(
            from: alice, to: bob, kind: .offer, sessionNonce: 0xDEAD_BEEF,
            partIndex: 1, partCount: 3, tokenSlice: Data(0..<10)
        )
        #expect(packet.encoded() == Data(hex: offerHex))
        #expect(try PrecisionPacket(decoding: Data(hex: offerHex)) == packet)
        #expect(try PrecisionPacket(decoding: Data(hex: offerHex).offsetSlice) == packet)
    }

    @Test func stopVector() throws {
        let packet = PrecisionPacket.control(from: alice, to: bob, kind: .stop, reason: .inBackground, sessionNonce: 7)
        let bytes = Data(hex: "01" + "00000000000000a1" + "00000000000000b2" + "03" + "02" + "00000007" + "01" + "00")
        #expect(packet.encoded() == bytes)
        #expect(try PrecisionPacket(decoding: bytes) == packet)
    }

    @Test(arguments: [PrecisionPacket.Kind.offer, .answer])
    func tokenKindsRoundTrip(kind: PrecisionPacket.Kind) throws {
        for count in [1, 95, 96] {
            let packet = try PrecisionPacket(
                from: alice, to: bob, kind: kind, sessionNonce: 0x0102_0304,
                partIndex: 7, partCount: 8, tokenSlice: token(count)
            )
            let bytes = packet.encoded()
            #expect(bytes.count == PrecisionPacket.fixedSize + count)
            #expect(try PrecisionPacket(decoding: bytes) == packet)
        }
    }

    @Test(arguments: [PrecisionPacket.Kind.stop, .decline])
    func controlKindsRoundTrip(kind: PrecisionPacket.Kind) throws {
        for reason in [PrecisionPacket.Reason.none, .busy, .inBackground, .unsupported, .failed] {
            let packet = PrecisionPacket.control(from: bob, to: alice, kind: kind, reason: reason, sessionNonce: .max)
            let bytes = packet.encoded()
            #expect(bytes.count == PrecisionPacket.fixedSize)
            #expect(try PrecisionPacket(decoding: bytes) == packet)
        }
    }

    @Test func largestPacketFitsAFrame() throws {
        let packet = try PrecisionPacket(
            from: alice, to: bob, kind: .offer, sessionNonce: 1,
            partIndex: 0, partCount: 1, tokenSlice: token(96)
        )
        #expect(packet.encoded().count == 121)
        #expect(PrecisionPacket.maxEncodedSize == 121)
        let frameSize = MeshFrameHeader.encodedSize + PacketSealer.payloadLength(plaintextCount: PrecisionPacket.maxEncodedSize)
        #expect(frameSize <= MeshFrame.maxEncodedSize)
    }

    // MARK: Splitting and reassembly

    @Test func fourHundredByteTokenSplitsAndReassemblesOutOfOrder() throws {
        let whole = token(400)
        let parts = try #require(PrecisionPacket.parts(from: alice, to: bob, kind: .offer, sessionNonce: 42, token: whole))
        #expect(parts.map(\.tokenSlice.count) == [96, 96, 96, 96, 16])
        #expect(parts.map(\.partIndex) == [0, 1, 2, 3, 4])
        #expect(parts.allSatisfy { $0.partCount == 5 && $0.encoded().count <= 121 })

        var reassembler = PrecisionTokenReassembler()
        var result: Data?
        for index in [3, 0, 4, 2, 1] {
            let wire = try PrecisionPacket(decoding: parts[index].encoded())
            #expect(result == nil)
            result = reassembler.add(wire, now: t0)
        }
        #expect(result == whole)
        #expect(reassembler.inProgressCount == 0)
    }

    @Test func partLimits() {
        #expect(PrecisionPacket.parts(from: alice, to: bob, kind: .offer, sessionNonce: 1, token: Data()) == nil)
        #expect(PrecisionPacket.parts(from: alice, to: bob, kind: .offer, sessionNonce: 1, token: token(769)) == nil)
        #expect(PrecisionPacket.parts(from: alice, to: bob, kind: .stop, sessionNonce: 1, token: token(10)) == nil)
        #expect(PrecisionPacket.parts(from: alice, to: bob, kind: .answer, sessionNonce: 1, token: token(768))?.count == 8)
        #expect(PrecisionPacket.parts(from: alice, to: bob, kind: .answer, sessionNonce: 1, token: token(96))?.count == 1)
        #expect(PrecisionPacket.parts(from: alice, to: bob, kind: .answer, sessionNonce: 1, token: token(97))?.count == 2)
    }

    @Test func reassemblerAcceptsRepeatsAndCompletesAgain() throws {
        let whole = token(200)
        let parts = try #require(PrecisionPacket.parts(from: alice, to: bob, kind: .answer, sessionNonce: 9, token: whole))
        var reassembler = PrecisionTokenReassembler()
        #expect(reassembler.add(parts[0], now: t0) == nil)
        #expect(reassembler.add(parts[0], now: t0) == nil)
        #expect(reassembler.add(parts[1], now: t0) == nil)
        #expect(reassembler.add(parts[2], now: t0) == whole)
        // Sent again (a re-send): completes again.
        #expect(reassembler.add(parts[2], now: t0) == nil)
        #expect(reassembler.add(parts[1], now: t0) == nil)
        #expect(reassembler.add(parts[0], now: t0) == whole)
    }

    @Test func reassemblerKeepsSessionsApart() throws {
        let first = try #require(PrecisionPacket.parts(from: alice, to: bob, kind: .offer, sessionNonce: 1, token: token(150, salt: 1)))
        let second = try #require(PrecisionPacket.parts(from: alice, to: bob, kind: .offer, sessionNonce: 2, token: token(150, salt: 2)))
        var reassembler = PrecisionTokenReassembler()
        #expect(reassembler.add(first[0], now: t0) == nil)
        #expect(reassembler.add(second[1], now: t0) == nil)
        #expect(reassembler.add(first[1], now: t0) == token(150, salt: 1))
        #expect(reassembler.add(second[0], now: t0) == token(150, salt: 2))
    }

    @Test func reassemblerIsBoundedToFourInProgress() throws {
        var reassembler = PrecisionTokenReassembler()
        var all: [[PrecisionPacket]] = []
        for nonce in UInt32(1)...5 {
            let parts = try #require(PrecisionPacket.parts(from: alice, to: bob, kind: .offer, sessionNonce: nonce, token: token(150)))
            all.append(parts)
            #expect(reassembler.add(parts[0], now: t0.addingTimeInterval(Double(nonce))) == nil)
            #expect(reassembler.inProgressCount <= 4)
        }
        // The oldest (nonce 1) was dropped: its second part starts over instead of completing.
        #expect(reassembler.add(all[0][1], now: t0.addingTimeInterval(6)) == nil)
        // Nonce 5 is still held.
        #expect(reassembler.add(all[4][1], now: t0.addingTimeInterval(6)) == token(150))
    }

    @Test func reassemblerForgetsAfterThirtySeconds() throws {
        let parts = try #require(PrecisionPacket.parts(from: alice, to: bob, kind: .offer, sessionNonce: 3, token: token(150)))
        var reassembler = PrecisionTokenReassembler()
        #expect(reassembler.add(parts[0], now: t0) == nil)
        #expect(reassembler.add(parts[1], now: t0.addingTimeInterval(30)) == nil)
        #expect(reassembler.add(parts[0], now: t0.addingTimeInterval(31)) == token(150))
    }

    @Test func reassemblerRestartsOnADifferentCount() throws {
        var reassembler = PrecisionTokenReassembler()
        let threeParts = try #require(PrecisionPacket.parts(from: alice, to: bob, kind: .offer, sessionNonce: 4, token: token(250)))
        let twoParts = try #require(PrecisionPacket.parts(from: alice, to: bob, kind: .offer, sessionNonce: 4, token: token(150, salt: 5)))
        #expect(reassembler.add(threeParts[0], now: t0) == nil)
        #expect(reassembler.add(threeParts[1], now: t0) == nil)
        #expect(reassembler.add(twoParts[1], now: t0) == nil)
        #expect(reassembler.add(threeParts[2], now: t0) == nil)
        #expect(reassembler.add(twoParts[0], now: t0) == nil)
        #expect(reassembler.add(twoParts[1], now: t0) == token(150, salt: 5))
    }

    @Test func reassemblerIgnoresControlPackets() {
        var reassembler = PrecisionTokenReassembler()
        let stop = PrecisionPacket.control(from: alice, to: bob, kind: .stop, reason: .none, sessionNonce: 1)
        #expect(reassembler.add(stop, now: t0) == nil)
        #expect(reassembler.inProgressCount == 0)
    }

    // MARK: Rejections

    @Test func everyTruncationIsRejected() {
        let bytes = Data(hex: offerHex)
        for length in 0..<bytes.count {
            #expect(throws: PacketCodingError.self) { try PrecisionPacket(decoding: bytes.prefix(length)) }
        }
        #expect(throws: PacketCodingError.invalidField) { try PrecisionPacket(decoding: bytes + Data([0])) }
    }

    @Test(arguments: [
        UInt8(0x11), // index 1, count 1
        0x22, 0x55, 0x88, 0xF8, // index not below count
        0x00, 0x10, // count 0
        0x09, 0x19, 0x0F // count 9 and above
    ])
    func badPartByteIsRejected(part: UInt8) {
        var bytes = Data(hex: offerHex)
        bytes[23] = part
        #expect(throws: PacketCodingError.invalidField) { try PrecisionPacket(decoding: bytes) }
    }

    @Test func tokenLengthOverNinetySixIsRejected() {
        let header = Data(hex: "01" + "00000000000000a1" + "00000000000000b2" + "01" + "00" + "00000001" + "01")
        // 97 announced and 97 present: 122 bytes, over the limit.
        #expect(throws: PacketCodingError.self) { try PrecisionPacket(decoding: header + Data([97]) + token(97)) }
        // 97 announced, 96 present.
        #expect(throws: PacketCodingError.invalidField) { try PrecisionPacket(decoding: header + Data([97]) + token(96)) }
        // 255 announced.
        #expect(throws: PacketCodingError.invalidField) { try PrecisionPacket(decoding: header + Data([255]) + token(20)) }
    }

    @Test func tokenLengthDisagreeingWithTheDataIsRejected() {
        let header = Data(hex: "01" + "00000000000000a1" + "00000000000000b2" + "01" + "00" + "00000001" + "01")
        #expect(throws: PacketCodingError.invalidField) { try PrecisionPacket(decoding: header + Data([10]) + token(11)) }
        #expect(throws: PacketCodingError.invalidField) { try PrecisionPacket(decoding: header + Data([10]) + token(9)) }
        #expect(throws: PacketCodingError.invalidField) { try PrecisionPacket(decoding: header + Data([0]) + token(1)) }
    }

    @Test func versionTwoIsRejected() {
        var bytes = Data(hex: offerHex)
        bytes[0] = 2
        #expect(throws: PacketCodingError.unsupportedVersion) { try PrecisionPacket(decoding: bytes) }
    }

    @Test func unknownKindOrReasonIsRejected() {
        for kind in [UInt8(0), 5, 0xFF] {
            var bytes = Data(hex: offerHex)
            bytes[17] = kind
            #expect(throws: PacketCodingError.invalidField) { try PrecisionPacket(decoding: bytes) }
        }
        var bytes = Data(hex: offerHex)
        bytes[18] = 5
        #expect(throws: PacketCodingError.invalidField) { try PrecisionPacket(decoding: bytes) }
    }

    @Test func fieldsInconsistentWithTheKindAreRejected() {
        // An offer with a reason.
        var withReason = Data(hex: offerHex)
        withReason[18] = 1
        #expect(throws: PacketCodingError.invalidField) { try PrecisionPacket(decoding: withReason) }
        // An offer without a token.
        let empty = Data(hex: "01" + "00000000000000a1" + "00000000000000b2" + "01" + "00" + "00000001" + "01" + "00")
        #expect(throws: PacketCodingError.invalidField) { try PrecisionPacket(decoding: empty) }
        // A stop with a token.
        let stopWithToken = Data(hex: "01" + "00000000000000a1" + "00000000000000b2" + "03" + "00" + "00000001" + "01" + "01" + "ff")
        #expect(throws: PacketCodingError.invalidField) { try PrecisionPacket(decoding: stopWithToken) }
        // A decline in two parts.
        let declineInParts = Data(hex: "01" + "00000000000000a1" + "00000000000000b2" + "04" + "01" + "00000001" + "02" + "00")
        #expect(throws: PacketCodingError.invalidField) { try PrecisionPacket(decoding: declineInParts) }
        // The throwing initializer applies the same rules.
        #expect(throws: PacketCodingError.invalidField) {
            try PrecisionPacket(from: alice, to: bob, kind: .offer, sessionNonce: 1, partIndex: 0, partCount: 1, tokenSlice: token(97))
        }
        #expect(throws: PacketCodingError.invalidField) {
            try PrecisionPacket(from: alice, to: bob, kind: .offer, sessionNonce: 1, partIndex: 2, partCount: 2, tokenSlice: token(5))
        }
    }

    @Test func hostileBytesNeverTrap() {
        var generator = SplitMix64(seed: 0x9EC1_5104)
        var decoded = 0
        for _ in 0..<5_000 {
            let length = Int.random(in: 0...130, using: &generator)
            var bytes = Data((0..<length).map { _ in UInt8.random(in: .min ... .max, using: &generator) })
            // Bias towards the interesting region: a valid version, kind and part byte.
            if length > 24, Bool.random(using: &generator) {
                bytes[0] = 1
                bytes[17] = UInt8.random(in: 1...4, using: &generator)
                bytes[18] = 0
                bytes[23] = 0x01
                bytes[24] = UInt8(truncatingIfNeeded: length - 25)
            }
            if let packet = try? PrecisionPacket(decoding: bytes) {
                decoded += 1
                #expect(packet.encoded() == bytes)
            }
        }
        #expect(decoded > 0)
    }

    // MARK: Direction

    @Test func directionVectorsBecomeDegreesClockwiseFromTheTopEdge() throws {
        func degrees(_ x: Double, _ y: Double, _ z: Double) throws -> Double {
            try #require(PrecisionGeometry.degrees(directionX: Float(x), y: Float(y), z: Float(z)))
        }
        func close(_ value: Double, _ expected: Double) -> Bool { abs(value - expected) < 0.01 }

        // Flat: ahead is +y.
        #expect(close(try degrees(0, 1, 0), 0))
        #expect(close(try degrees(1, 0, 0), 90))
        #expect(close(try degrees(-1, 0, 0), -90))
        #expect(close(try degrees(0, -1, 0), -180))
        #expect(close(try degrees(sin(.pi / 4), cos(.pi / 4), 0), 45))
        // Upright: ahead is -z, out of the back.
        #expect(close(try degrees(0, 0, -1), 0))
        #expect(close(try degrees(sin(.pi / 6), 0, -cos(.pi / 6)), 30))
        #expect(close(try degrees(0, 0, 1), -180))
        // Tilted 60°, friend at 120° (behind, to the right): x = sin a, y = cos a cos t, z = -cos a sin t.
        let a = 120.0 * .pi / 180, t = 60.0 * .pi / 180
        #expect(close(try degrees(sin(a), cos(a) * cos(t), -cos(a) * sin(t)), 120))
        // Not normalized: same answer.
        #expect(close(try degrees(0, 0, -3), 0))

        #expect(PrecisionGeometry.degrees(directionX: 0, y: 0, z: 0) == nil)
        #expect(PrecisionGeometry.degrees(directionX: .nan, y: 1, z: 0) == nil)
        #expect(PrecisionGeometry.degrees(directionX: 0, y: .infinity, z: 0) == nil)
    }

    @Test func horizontalAnglesBecomeDegrees() throws {
        #expect(abs(try #require(PrecisionGeometry.degrees(horizontalAngleRadians: .pi / 2)) - 90) < 0.01)
        #expect(abs(try #require(PrecisionGeometry.degrees(horizontalAngleRadians: -.pi / 4)) + 45) < 0.01)
        // Float.pi is a hair under π, so this lands just under 180, at the wrap.
        #expect(abs(abs(try #require(PrecisionGeometry.degrees(horizontalAngleRadians: .pi))) - 180) < 0.01)
        #expect(PrecisionGeometry.degrees(horizontalAngleRadians: .nan) == nil)
        #expect(PrecisionGeometry.normalized(540) == -180)
        #expect(PrecisionGeometry.normalized(-190) == 170)
        #expect(PrecisionGeometry.normalized(180) == -180)
        #expect(PrecisionGeometry.normalized(-180) == -180)
        #expect(PrecisionGeometry.normalized(359) == -1)
    }

    @Test func unsupportedRangingHasNothing() {
        let ranging = UnsupportedRanging()
        #expect(ranging.capabilities == .none)
        #expect(ranging.makeLocalToken() == nil)
        #expect(!ranging.begin(peerToken: token(10), cameraAssistance: true))
        #if !os(iOS)
        #expect(makePrecisionRanging().capabilities == .none)
        #endif
    }
}
