import Foundation
import Testing
@testable import FriendFinderKit

@Suite struct AnnouncementCodecTests {
    typealias F = AnnouncementFixtures

    // MARK: - Interoperability

    @Test func decodesTheNodeSignedPart() throws {
        let part = try #require(AnnouncementCodec.decodePart(F.nodeSignedPart, key: F.key))
        #expect(part.id == 0x0123_4567_89AB_CDEF)
        #expect(part.issuedAtSeconds == 1_797_076_800)
        #expect(part.validMinutes == 90)
        #expect(part.kind == .scheduleChange)
        #expect(part.partIndex == 0)
        #expect(part.partCount == 1)
        #expect(String(decoding: part.textSlice, as: UTF8.self) == F.nodeText)
        #expect(part.rawValue == F.nodeSignedPart)
        #expect(part.expiresAt == F.base.addingTimeInterval(90 * 60))
    }

    @Test func decodesTheSwiftPartNodeVerified() throws {
        let part = try #require(AnnouncementCodec.decodePart(F.swiftSignedPart, key: F.key))
        #expect(part.id == 0xFEDC_BA98_7654_3210)
        #expect(part.issuedAtSeconds == 1_797_080_400)
        #expect(part.validMinutes == 120)
        #expect(part.kind == .weather)
        #expect(String(decoding: part.textSlice, as: UTF8.self) == F.swiftText)
    }

    @Test func exactLayoutOfAKnownPart() throws {
        // Same fields as the Node vector: the signed bytes must match Node's byte for byte.
        let parts = try AnnouncementCodec.makeParts(
            id: 0x0123_4567_89AB_CDEF, kind: .scheduleChange, text: F.nodeText,
            issuedAt: F.base.addingTimeInterval(0.9), validMinutes: 90, credentials: F.credentials
        )
        #expect(parts.count == 1)
        let part = parts[0]
        #expect(part.count == 18 + 36 + 64)
        #expect(part.prefix(18).hex == "01" + "0123456789abcdef" + "6b1d3740" + "005a" + "01" + "01" + "24")
        #expect(part.prefix(18 + 36) == F.nodeSignedPart.prefix(18 + 36))
        #expect(F.key.verifies(part.suffix(64), for: AnnouncementCodec.signatureDomain + part.prefix(54)))
    }

    // MARK: - Round trips

    @Test func roundTripOnePart() throws {
        let parts = try F.decodedParts(id: 7, kind: .urgent, text: "  Evacuare: poarta de nord! \n", validMinutes: 1440)
        #expect(parts.count == 1)
        #expect(String(decoding: parts[0].textSlice, as: UTF8.self) == "Evacuare: poarta de nord!")
        #expect(parts[0].kind == .urgent)
        #expect(parts[0].validMinutes == 1440)
    }

    @Test func roundTripFourPartsWithDiacriticsAndEmojiAtTheCut() throws {
        let text = F.fourPartText
        let raw = try AnnouncementCodec.makeParts(
            id: 42, kind: .weather, text: text, issuedAt: F.base, validMinutes: 30, credentials: F.credentials
        )
        #expect(raw.count == 4)
        var joined = Data()
        for (index, bytes) in raw.enumerated() {
            #expect(bytes.count <= AnnouncementCodec.maxPartSize)
            let part = try #require(AnnouncementCodec.decodePart(bytes, key: F.key))
            #expect(part.partIndex == index)
            #expect(part.partCount == 4)
            #expect(part.textSlice.count <= AnnouncementCodec.maxSliceBytes)
            #expect(F.isValidUTF8(part.textSlice))
            joined.append(part.textSlice)
        }
        // The emoji did not fit after 74 bytes of "ă": the first slice stops before it.
        #expect(try #require(AnnouncementCodec.decodePart(raw[0], key: F.key)).textSlice.count == 74)
        #expect(String(decoding: joined, as: UTF8.self) == text)
    }

    @Test func usesAsFewPartsAsPossible() throws {
        #expect(try F.decodedParts(id: 1, text: String(repeating: "a", count: 76)).count == 1)
        #expect(try F.decodedParts(id: 1, text: String(repeating: "a", count: 77)).count == 2)
        #expect(try F.decodedParts(id: 1, text: String(repeating: "🎉", count: 76)).count == 4) // 304 bytes
        #expect(try F.decodedParts(id: 1, text: String(repeating: "ș", count: 152)).count == 4)
    }

    @Test func aCharacterLongerThanASliceIsCutBetweenScalars() throws {
        let long = "e" + String(repeating: "\u{0301}", count: 40) // one Character, 81 bytes
        #expect(long.count == 1)
        let parts = try F.decodedParts(id: 3, text: "Ok " + long)
        #expect(parts.count == 2)
        var joined = Data()
        for part in parts {
            #expect(F.isValidUTF8(part.textSlice))
            joined.append(part.textSlice)
        }
        #expect(String(decoding: joined, as: UTF8.self) == "Ok " + long)
    }

    @Test func decodesASliceWithANonZeroStartIndex() throws {
        let slice = F.nodeSignedPart.offsetSlice
        #expect(slice.startIndex != 0)
        let part = try #require(AnnouncementCodec.decodePart(slice, key: F.key))
        #expect(part.rawValue == F.nodeSignedPart)
        #expect(part.rawValue.startIndex == 0)
        #expect(part.textSlice.startIndex == 0)
    }

    // MARK: - Encoder errors

    @Test func encoderRejectsBadInput() {
        func make(_ text: String, minutes: Int = 60, at date: Date = F.base) throws -> [Data] {
            try AnnouncementCodec.makeParts(
                id: 1, kind: .information, text: text, issuedAt: date, validMinutes: minutes, credentials: F.credentials
            )
        }
        #expect(throws: AnnouncementError.emptyText) { try make("") }
        #expect(throws: AnnouncementError.emptyText) { try make(" \n\t ") }
        #expect(throws: AnnouncementError.textTooLong) { try make(String(repeating: "a", count: 305)) }
        // 304 bytes that cannot be packed into 4 slices of 76 bytes between characters.
        let unpackable = "a" + String(repeating: "—", count: 101)
        #expect(unpackable.utf8.count == 304)
        #expect(throws: AnnouncementError.textTooLong) { try make(unpackable) }
        #expect(throws: AnnouncementError.invalidDuration) { try make("x", minutes: 0) }
        #expect(throws: AnnouncementError.invalidDuration) { try make("x", minutes: 1441) }
        #expect(throws: AnnouncementError.invalidDuration) { try make("x", at: Date(timeIntervalSince1970: -1)) }
        #expect(throws: AnnouncementError.invalidDuration) { try make("x", at: Date(timeIntervalSince1970: 5e9)) }
        #expect(throws: Never.self) { try make(String(repeating: "a", count: 304)) }
        #expect(throws: Never.self) { try make("x", minutes: 1) }
        #expect(throws: Never.self) { try make("x", minutes: 1440) }
    }

    // MARK: - Decoder rejections

    @Test func craftedControlPartIsAccepted() {
        // The helper itself makes valid parts; each rejection below changes one thing.
        #expect(AnnouncementCodec.decodePart(F.craftedPart(), key: F.key) != nil)
        #expect(AnnouncementCodec.decodePart(F.craftedPart(index: 3, count: 4), key: F.key) != nil)
        #expect(AnnouncementCodec.decodePart(F.craftedPart(text: Data()), key: F.key) != nil)
        #expect(AnnouncementCodec.decodePart(F.craftedPart(text: Data(repeating: 0x41, count: 76)), key: F.key) != nil)
        #expect(AnnouncementCodec.decodePart(F.craftedPart(kind: 3), key: F.key) != nil)
    }

    @Test func rejectsEveryFlippedBit() {
        let part = F.nodeSignedPart
        for bit in 0..<(part.count * 8) {
            var flipped = part
            flipped[bit / 8] ^= UInt8(1) << UInt8(bit % 8)
            #expect(AnnouncementCodec.decodePart(flipped, key: F.key) == nil, "bit \(bit)")
        }
    }

    @Test func rejectsTheWrongKey() {
        let other = OrganizerCredentials(code: "another-organizer").verifyingKey
        #expect(AnnouncementCodec.decodePart(F.nodeSignedPart, key: other) == nil)
    }

    @Test func rejectsEveryTruncationAndAnExtension() {
        let part = F.nodeSignedPart
        for length in 0..<part.count {
            #expect(AnnouncementCodec.decodePart(part.prefix(length), key: F.key) == nil, "length \(length)")
        }
        #expect(AnnouncementCodec.decodePart(part + Data([0]), key: F.key) == nil)
    }

    @Test func rejectsTextLengthDisagreeingWithTheData() {
        let text = Data("Hello world!".utf8) // 12 bytes
        #expect(AnnouncementCodec.decodePart(F.craftedPart(textLength: 10, text: text), key: F.key) == nil)
        #expect(AnnouncementCodec.decodePart(F.craftedPart(textLength: 14, text: text), key: F.key) == nil)
        #expect(AnnouncementCodec.decodePart(F.craftedPart(textLength: 77, text: Data(repeating: 0x41, count: 77)),
                                             key: F.key) == nil)
        #expect(AnnouncementCodec.decodePart(F.craftedPart(textLength: 255, text: text), key: F.key) == nil)
    }

    @Test func rejectsBadHeaderFields() {
        let cases: [(String, Data)] = [
            ("index == count", F.craftedPart(index: 2, count: 2)),
            ("index > count", F.craftedPart(index: 15, count: 4)),
            ("count 0", F.craftedPart(index: 0, count: 0)),
            ("count 5", F.craftedPart(index: 0, count: 5)),
            ("count 15", F.craftedPart(index: 0, count: 15)),
            ("version 0", F.craftedPart(version: 0)),
            ("version 2", F.craftedPart(version: 2)),
            ("validMinutes 0", F.craftedPart(validMinutes: 0)),
            ("validMinutes 1441", F.craftedPart(validMinutes: 1441)),
            ("validMinutes max", F.craftedPart(validMinutes: .max)),
            ("kind 4", F.craftedPart(kind: 4)),
            ("kind 255", F.craftedPart(kind: 255))
        ]
        for (name, bytes) in cases {
            #expect(AnnouncementCodec.decodePart(bytes, key: F.key) == nil, "\(name)")
        }
    }

    @Test func survivesRandomInput() {
        var generator = SplitMix64(seed: 0xA11CE)
        for _ in 0..<2_000 {
            let length = Int.random(in: 0...200, using: &generator)
            var bytes = Data((0..<length).map { _ in UInt8.random(in: 0...255, using: &generator) })
            if length > 17, Bool.random(using: &generator) {
                // Plausible header so the deeper checks run too.
                bytes[0] = 1
                bytes[13] = 0
                bytes[14] = 60
                bytes[15] = 0
                bytes[16] = 0x01
                bytes[17] = UInt8(max(0, min(255, length - 82)))
            }
            #expect(AnnouncementCodec.decodePart(bytes.offsetSlice, key: F.key) == nil)
        }
    }

    @Test func sizeConstants() {
        #expect(AnnouncementCodec.minPartSize == 82)
        #expect(AnnouncementCodec.maxPartSize == 158)
        #expect(AnnouncementCodec.headerSize + AnnouncementCodec.maxSliceBytes + AnnouncementCodec.signatureSize
            == AnnouncementCodec.maxPartSize)
        #expect(AnnouncementCodec.maxTextBytes == 304)
    }
}
