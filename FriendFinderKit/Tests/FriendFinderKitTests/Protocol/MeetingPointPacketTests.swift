import Foundation
import Testing
@testable import FriendFinderKit

private let setter = FriendID(rawValue: 0x0102_0304_0506_0708)
/// 2026-12-12T12:00:00.123Z.
private let setAt: UInt64 = 1_797_076_800_123

private let pointHex =
    "01" + "0102030405060708" + "000001a26a1fd27b" + "00" + "1a7afc9a" + "0f8eee68" + "04" + "41696369"
private let clearedHex =
    "01" + "0102030405060708" + "000001a26a1fd27c" + "01" + "00000000" + "00000000" + "00"

private let bucharest = Coordinate(latitude: 44.4267674, longitude: 26.1025384)

/// The bytes of a point packet with the given fields, built by hand.
private func raw(
    version: String = "01", flags: String = "00", lat: String = "1a7afc9a", lon: String = "0f8eee68",
    length: String? = nil, label: Data = Data("Aici".utf8)
) -> Data {
    let declared = length ?? String(format: "%02x", label.count)
    return Data(hex: version + "0102030405060708" + "000001a26a1fd27b" + flags + lat + lon + declared) + label
}

@Suite struct MeetingPointPacketTests {
    // MARK: Vectors and round trips

    @Test func pointVector() throws {
        let packet = MeetingPointPacket(setBy: setter, setAtMillis: setAt, coordinate: bucharest, label: "Aici")
        #expect(try packet.encoded() == Data(hex: pointHex))
        let decoded = try MeetingPointPacket(decoding: Data(hex: pointHex))
        #expect(decoded == packet)
        #expect(try MeetingPointPacket(decoding: Data(hex: pointHex).offsetSlice) == packet)
        #expect(decoded.coordinate == bucharest)
    }

    @Test func clearedVector() throws {
        let packet = MeetingPointPacket.cleared(setBy: setter, setAtMillis: setAt + 1)
        #expect(try packet.encoded() == Data(hex: clearedHex))
        let decoded = try MeetingPointPacket(decoding: Data(hex: clearedHex))
        #expect(decoded == packet)
        #expect(decoded.isCleared)
    }

    @Test func frameTypeIsNotThePrecisionOne() {
        #expect(MeetingPointPacket.frameTypeByte == 0x14)
        #expect(MeetingPointPacket.frameTypeByte != 0x13)
    }

    @Test func sizesStayInTheBudget() throws {
        let plaintextBudget = 180 - 22 - 8 - 12 - 16
        #expect(plaintextBudget == 122)
        let empty = MeetingPointPacket(setBy: setter, setAtMillis: setAt, coordinate: bucharest, label: "")
        let full = MeetingPointPacket(setBy: setter, setAtMillis: setAt, coordinate: bucharest, label: String(repeating: "x", count: 99))
        #expect(try empty.encoded().count == 27)
        #expect(try full.encoded().count == 59)
        #expect(MeetingPointPacket.maxEncodedSize == 59)
        #expect(MeetingPointPacket.maxEncodedSize <= plaintextBudget)
        #expect(try MeetingPointPacket.cleared(setBy: setter, setAtMillis: 1).encoded().count == 27)
    }

    @Test func extremesRoundTrip() throws {
        for (lat, lon) in [(90.0, 180.0), (-90.0, -180.0), (0.0, 0.0), (-33.8567844, -151.2152967)] {
            let packet = MeetingPointPacket(
                setBy: FriendID(rawValue: .max), setAtMillis: .max, coordinate: Coordinate(latitude: lat, longitude: lon), label: "x"
            )
            #expect(try MeetingPointPacket(decoding: packet.encoded()) == packet)
        }
    }

    @Test func setAtIsBigEndian() throws {
        let packet = MeetingPointPacket(setBy: setter, setAtMillis: 0x0102_0304_0506_0708, coordinate: bucharest, label: "")
        #expect(try packet.encoded()[9..<17] == Data([1, 2, 3, 4, 5, 6, 7, 8]))
    }

    // MARK: Rejections

    @Test func rejectsWrongVersion() {
        #expect(throws: PacketCodingError.unsupportedVersion) { try MeetingPointPacket(decoding: raw(version: "00")) }
        #expect(throws: PacketCodingError.unsupportedVersion) { try MeetingPointPacket(decoding: raw(version: "02")) }
    }

    @Test func rejectsWrongLength() {
        #expect(throws: PacketCodingError.wrongLength) { try MeetingPointPacket(decoding: Data()) }
        #expect(throws: PacketCodingError.wrongLength) { try MeetingPointPacket(decoding: Data(hex: pointHex).prefix(26)) }
        // 60 bytes: one more than the largest packet.
        let tooLong = raw(length: "20", label: Data(repeating: 0x61, count: 33))
        #expect(tooLong.count == 60)
        #expect(throws: PacketCodingError.wrongLength) { try MeetingPointPacket(decoding: tooLong) }
    }

    @Test func rejectsLabelLengthAboveLimit() {
        // 33 declared and present: 60 bytes is a length error; 33 declared with 32 present is a field error.
        #expect(throws: PacketCodingError.invalidField) {
            try MeetingPointPacket(decoding: raw(length: "21", label: Data(repeating: 0x61, count: 32)))
        }
        #expect(throws: PacketCodingError.invalidField) {
            try MeetingPointPacket(decoding: raw(length: "ff", label: Data(repeating: 0x61, count: 4)))
        }
    }

    @Test func rejectsLabelLengthThatDisagreesWithTheRest() {
        #expect(throws: PacketCodingError.invalidField) { try MeetingPointPacket(decoding: raw(length: "05")) }
        #expect(throws: PacketCodingError.invalidField) { try MeetingPointPacket(decoding: raw(length: "03")) }
        #expect(throws: PacketCodingError.invalidField) { try MeetingPointPacket(decoding: raw(length: "00")) }
    }

    @Test func rejectsInvalidUTF8() {
        #expect(throws: PacketCodingError.invalidField) {
            try MeetingPointPacket(decoding: raw(label: Data([0x41, 0xFF, 0xFE, 0x42])))
        }
        // A character cut in the middle.
        #expect(throws: PacketCodingError.invalidField) {
            try MeetingPointPacket(decoding: raw(label: Data([0x41, 0xC8])))
        }
    }

    @Test func rejectsCoordinatesOutOfRange() throws {
        // 900000001 = 0x35A4E901, -900000001 as two's complement, 1800000001 = 0x6B49D201.
        #expect(throws: PacketCodingError.invalidField) { try MeetingPointPacket(decoding: raw(lat: "35a4e901")) }
        #expect(throws: PacketCodingError.invalidField) { try MeetingPointPacket(decoding: raw(lat: "ca5b16ff")) }
        #expect(throws: PacketCodingError.invalidField) { try MeetingPointPacket(decoding: raw(lon: "6b49d201")) }
        #expect(throws: PacketCodingError.invalidField) { try MeetingPointPacket(decoding: raw(lon: "94b62dff")) }
        #expect(throws: PacketCodingError.invalidField) { try MeetingPointPacket(decoding: raw(lat: "7fffffff")) }
        // Exactly 90 and 180 degrees are fine.
        let edge = try MeetingPointPacket(decoding: raw(lat: "35a4e900", lon: "6b49d200"))
        #expect(edge.coordinate == Coordinate(latitude: 90, longitude: 180))
    }

    @Test(arguments: ["02", "04", "80", "ff", "03"])
    func rejectsUnknownFlagBits(flags: String) {
        #expect(throws: PacketCodingError.invalidField) { try MeetingPointPacket(decoding: raw(flags: flags)) }
    }

    @Test func rejectsClearedWithContent() {
        #expect(throws: PacketCodingError.invalidField) { try MeetingPointPacket(decoding: raw(flags: "01")) }
        #expect(throws: PacketCodingError.invalidField) {
            try MeetingPointPacket(decoding: raw(flags: "01", lat: "00000001", lon: "00000000", label: Data()))
        }
        #expect(throws: PacketCodingError.invalidField) {
            try MeetingPointPacket(decoding: raw(flags: "01", lat: "00000000", lon: "ffffffff", label: Data()))
        }
        #expect(throws: PacketCodingError.invalidField) {
            try MeetingPointPacket(decoding: raw(flags: "01", lat: "00000000", lon: "00000000"))
        }
    }

    @Test func encodingRejectsBadCoordinates() {
        for (lat, lon) in [(90.1, 0.0), (0.0, 180.1), (.nan, 0.0), (0.0, .infinity), (-91.0, 0.0)] {
            let packet = MeetingPointPacket(setBy: setter, setAtMillis: 1, coordinate: Coordinate(latitude: lat, longitude: lon), label: "")
            #expect(throws: PacketCodingError.invalidField) { try packet.encoded() }
        }
    }

    // MARK: Labels

    @Test func asciiLabelIsCutAt32Bytes() throws {
        let packet = MeetingPointPacket(setBy: setter, setAtMillis: 1, coordinate: bucharest, label: String(repeating: "a", count: 40))
        #expect(packet.label.utf8.count == 32)
        #expect(try MeetingPointPacket(decoding: packet.encoded()).label == String(repeating: "a", count: 32))
    }

    @Test func romanianDiacriticsAreNotSplit() throws {
        // Every diacritic is 2 bytes: 16 fit exactly.
        let sixteen = String(repeating: "ș", count: 16)
        #expect(MeetingPointPacket.normalisedLabel(String(repeating: "ș", count: 20)) == sixteen)
        // After one ASCII byte, 15 fit (31 bytes); the 16th would end at byte 33.
        let odd = "a" + String(repeating: "ț", count: 20)
        let cut = MeetingPointPacket.normalisedLabel(odd)
        #expect(cut == "a" + String(repeating: "ț", count: 15))
        #expect(cut.utf8.count == 31)
        let packet = MeetingPointPacket(setBy: setter, setAtMillis: 1, coordinate: bucharest, label: "Ne vedem la fântână, ăștia vin ți")
        let decoded = try MeetingPointPacket(decoding: packet.encoded())
        #expect(decoded.label == packet.label)
        #expect(decoded.label.utf8.count <= 32)
        #expect(Data(decoded.label.utf8).count == decoded.label.utf8.count)
    }

    @Test func emojiAreNotSplit() throws {
        #expect(MeetingPointPacket.normalisedLabel(String(repeating: "🙂", count: 10)) == String(repeating: "🙂", count: 8))
        #expect(MeetingPointPacket.normalisedLabel("a" + String(repeating: "🙂", count: 10)) == "a" + String(repeating: "🙂", count: 7))
        // A family is one Character of 25 bytes: kept whole or dropped whole.
        let family = "👨‍👩‍👧‍👦"
        #expect(family.utf8.count == 25)
        #expect(MeetingPointPacket.normalisedLabel("ab" + family) == "ab" + family)
        #expect(MeetingPointPacket.normalisedLabel("abcdefgh" + family) == "abcdefgh")
        // A letter and its combining accent stay together.
        let accented = String(repeating: "e\u{301}", count: 12)
        #expect(MeetingPointPacket.normalisedLabel(accented).utf8.count == 30)
        let packet = MeetingPointPacket(setBy: setter, setAtMillis: 1, coordinate: bucharest, label: "🙂" + family + family)
        #expect(try MeetingPointPacket(decoding: packet.encoded()) == packet)
    }

    @Test func controlCharactersAndEdgeSpaceAreDropped() throws {
        #expect(MeetingPointPacket.normalisedLabel("Ne\nvedem\u{0}\taici\r") == "Nevedemaici")
        #expect(MeetingPointPacket.normalisedLabel("  Aici \n") == "Aici")
        #expect(MeetingPointPacket.normalisedLabel("a b") == "a b")
        #expect(MeetingPointPacket.normalisedLabel("\u{202E}cod\u{202C}") == "cod")
        #expect(MeetingPointPacket.normalisedLabel("a\u{2028}b\u{2029}c") == "abc")
        #expect(MeetingPointPacket.normalisedLabel("\n\t\u{7}") == "")
        #expect(MeetingPointPacket.normalisedLabel("   ") == "")
        // The cut can leave a space at the end; it is trimmed.
        #expect(MeetingPointPacket.normalisedLabel(String(repeating: "a", count: 31) + " bbb") == String(repeating: "a", count: 31))
        let packet = MeetingPointPacket(setBy: setter, setAtMillis: 1, coordinate: bucharest, label: "x\ny")
        #expect(packet.label == "xy")
    }

    @Test func decodingCleansTheLabelToo() throws {
        let decoded = try MeetingPointPacket(decoding: raw(label: Data("A\ni ".utf8)))
        #expect(decoded.label == "Ai")
    }

    @Test func normalisationIsIdempotent() {
        let samples = [
            "", "Aici", "  x  ", "ș" + String(repeating: "ț", count: 30), String(repeating: "🙂", count: 9),
            "a\nb\tc", "👨‍👩‍👧‍👦👨‍👩‍👧‍👦", String(repeating: "e\u{301}", count: 40), "\u{202E}x" + String(repeating: " ", count: 40) + "y"
        ]
        for sample in samples {
            let once = MeetingPointPacket.normalisedLabel(sample)
            #expect(MeetingPointPacket.normalisedLabel(once) == once)
            #expect(once.utf8.count <= 32)
        }
    }
}
