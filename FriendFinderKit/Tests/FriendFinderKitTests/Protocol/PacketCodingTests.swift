import Foundation
import Testing
@testable import FriendFinderKit

private func hex(_ string: String) -> Data {
    var bytes = [UInt8]()
    var index = string.startIndex
    while index < string.endIndex {
        let next = string.index(index, offsetBy: 2)
        bytes.append(UInt8(string[index..<next], radix: 16)!)
        index = next
    }
    return Data(bytes)
}

private let member = FriendID(rawValue: 0x0102_0304_0506_0708)
private let fixTime = Date(timeIntervalSince1970: 1_797_076_800)

private func position(
    lat: Double = 44.4267674, lon: Double = 26.1025384,
    accuracy: UInt8? = 12, battery: UInt8? = 87
) -> PositionPacket {
    PositionPacket(
        memberID: member,
        state: .fix(.init(time: fixTime, coordinate: Coordinate(latitude: lat, longitude: lon), accuracyMeters: accuracy)),
        battery: battery
    )
}

@Suite struct PacketCodingTests {
    // MARK: Vectors

    @Test func positionVectorOne() throws {
        let bytes = hex("0101020304050607086b1d37401a7afc9a0f8eee680c5700")
        let packet = position()
        #expect(try packet.encoded() == bytes)
        #expect(try PositionPacket(decoding: bytes) == packet)
    }

    @Test func positionVectorTwo() throws {
        let bytes = hex("0101020304050607086b1d3740ebd1dd5ca5de6079ffff00")
        let packet = position(lat: -33.8567844, lon: -151.2152967, accuracy: nil, battery: nil)
        #expect(try packet.encoded() == bytes)
        #expect(try PositionPacket(decoding: bytes) == packet)
    }

    @Test func profileVector() throws {
        let bytes = hex("01010203040506070805496f616e61")
        let packet = ProfilePacket(memberID: member, name: "Ioana")
        #expect(packet.encoded() == bytes)
        #expect(try ProfilePacket(decoding: bytes) == packet)
    }

    @Test func pingVector() throws {
        let bytes = hex("0101020304050607081112131415161718")
        let packet = PingPacket(from: member, to: FriendID(rawValue: 0x1112_1314_1516_1718))
        #expect(packet.encoded() == bytes)
        #expect(try PingPacket(decoding: bytes) == packet)
    }

    // MARK: Round trips

    @Test func positionRoundTrips() throws {
        let cases: [PositionPacket] = [
            position(lat: -33.8567844, lon: -151.2152967),
            position(lat: 90, lon: 180, accuracy: 0, battery: 0),
            position(lat: -90, lon: -180, accuracy: 254, battery: 100),
            position(accuracy: nil, battery: nil),
            PositionPacket(memberID: member, state: .paused, battery: 50),
            PositionPacket(memberID: member, state: .noFix, battery: nil),
        ]
        for packet in cases {
            let data = try packet.encoded()
            #expect(data.count == PositionPacket.encodedSize)
            #expect(try PositionPacket(decoding: data) == packet)
        }
    }

    @Test func pausedAndNoFixZeroTheFixFields() throws {
        let paused = try PositionPacket(memberID: member, state: .paused, battery: 1).encoded()
        #expect(paused == hex("010102030405060708" + "00000000" + "00000000" + "00000000" + "ff" + "01" + "01"))
        let noFix = try PositionPacket(memberID: member, state: .noFix, battery: nil).encoded()
        #expect(noFix == hex("010102030405060708" + "00000000" + "00000000" + "00000000" + "ff" + "ff" + "02"))
    }

    @Test func quantisationErrorIsBelowOneTenMillionth() throws {
        for (lat, lon) in [(12.34567891234, -98.76543219876), (-0.00000004, 0.00000004), (89.99999996, 179.99999996)] {
            let decoded = try PositionPacket(decoding: position(lat: lat, lon: lon).encoded())
            guard case .fix(let fix) = decoded.state else { Issue.record("expected fix"); return }
            #expect(abs(fix.coordinate.latitude - lat) < 1e-7)
            #expect(abs(fix.coordinate.longitude - lon) < 1e-7)
        }
    }

    @Test func fixTimeZeroWithoutFlagsDecodesAsNoFix() throws {
        // A fix dated 1970 would be shown as a position; it means no fix.
        let packet = PositionPacket(
            memberID: member,
            state: .fix(.init(time: Date(timeIntervalSince1970: 0), coordinate: Coordinate(latitude: 1, longitude: 2), accuracyMeters: 3)),
            battery: 4
        )
        let data = try packet.encoded()
        #expect(data == hex("010102030405060708" + "00000000" + "00989680" + "01312d00" + "03" + "04" + "00"))
        #expect(try PositionPacket(decoding: data) == PositionPacket(memberID: member, state: .noFix, battery: 4))

        // One second after the epoch is still a fix.
        var later = data
        later[12] = 1
        guard case .fix(let fix) = try PositionPacket(decoding: later).state else {
            Issue.record("expected a fix")
            return
        }
        #expect(fix.time == Date(timeIntervalSince1970: 1))
    }

    @Test func profileRoundTrips() throws {
        for name in ["", "Ioana", "Ștefan", String(repeating: "a", count: 24)] {
            let packet = ProfilePacket(memberID: member, name: name)
            let data = packet.encoded()
            #expect(data.count == 10 + name.utf8.count)
            #expect(try ProfilePacket(decoding: data) == packet)
        }
    }

    @Test func pingRoundTrips() throws {
        let packet = PingPacket(from: FriendID(rawValue: 0), to: FriendID(rawValue: .max))
        #expect(try PingPacket(decoding: packet.encoded()) == packet)
    }

    // MARK: Clamping

    @Test func accuracyAndBatteryClamp() throws {
        let decoded = try PositionPacket(decoding: position(accuracy: 255, battery: 150).encoded())
        guard case .fix(let fix) = decoded.state else { Issue.record("expected fix"); return }
        #expect(fix.accuracyMeters == 254)
        #expect(decoded.battery == 100)
    }

    @Test func decodingReadsHighBatteryAsHundred() throws {
        var data = try position().encoded()
        data[22] = 101
        #expect(try PositionPacket(decoding: data).battery == 100)
    }

    // MARK: Rejections

    @Test func positionRejectsBadInput() throws {
        let good = try position().encoded()
        #expect(throws: PacketCodingError.wrongLength) { try PositionPacket(decoding: good.dropLast()) }
        #expect(throws: PacketCodingError.wrongLength) { try PositionPacket(decoding: good + [0]) }
        var v2 = good
        v2[0] = 2
        #expect(throws: PacketCodingError.unsupportedVersion) { try PositionPacket(decoding: v2) }
        #expect(throws: PacketCodingError.invalidField) { try position(lat: 90.5).encoded() }
        #expect(throws: PacketCodingError.invalidField) { try position(lon: -181).encoded() }
        #expect(throws: PacketCodingError.invalidField) { try position(lat: .nan).encoded() }
        #expect(throws: PacketCodingError.invalidField) { try position(lon: .infinity).encoded() }
        let early = PositionPacket(
            memberID: member,
            state: .fix(.init(time: Date(timeIntervalSince1970: -1), coordinate: Coordinate(latitude: 0, longitude: 0), accuracyMeters: nil)),
            battery: nil
        )
        #expect(throws: PacketCodingError.invalidField) { try early.encoded() }
        let late = PositionPacket(
            memberID: member,
            state: .fix(.init(time: Date(timeIntervalSince1970: 4_294_967_296), coordinate: Coordinate(latitude: 0, longitude: 0), accuracyMeters: nil)),
            battery: nil
        )
        #expect(throws: PacketCodingError.invalidField) { try late.encoded() }
    }

    @Test func profileRejectsBadInput() throws {
        let good = ProfilePacket(memberID: member, name: "Ioana").encoded()
        #expect(throws: PacketCodingError.wrongLength) { try ProfilePacket(decoding: good.prefix(9)) }
        #expect(throws: PacketCodingError.wrongLength) { try ProfilePacket(decoding: Data(count: 35)) }
        var v2 = good
        v2[0] = 2
        #expect(throws: PacketCodingError.unsupportedVersion) { try ProfilePacket(decoding: v2) }
        var tooLong = good
        tooLong[9] = 6
        #expect(throws: PacketCodingError.invalidField) { try ProfilePacket(decoding: tooLong) }
        var tooShort = good
        tooShort[9] = 4
        #expect(throws: PacketCodingError.invalidField) { try ProfilePacket(decoding: tooShort) }
        #expect(throws: PacketCodingError.invalidField) { try ProfilePacket(decoding: good.dropLast()) }
        let badUTF8 = Data(good.prefix(9)) + [2, 0xFF, 0xFE]
        #expect(throws: PacketCodingError.invalidField) { try ProfilePacket(decoding: badUTF8) }
        let length25 = Data(good.prefix(9)) + [25] + Data(repeating: 0x61, count: 24)
        #expect(throws: PacketCodingError.invalidField) { try ProfilePacket(decoding: length25) }
    }

    @Test func pingRejectsBadInput() throws {
        let good = PingPacket(from: member, to: member).encoded()
        #expect(throws: PacketCodingError.wrongLength) { try PingPacket(decoding: good.dropLast()) }
        #expect(throws: PacketCodingError.wrongLength) { try PingPacket(decoding: good + [0]) }
        var v2 = good
        v2[0] = 2
        #expect(throws: PacketCodingError.unsupportedVersion) { try PingPacket(decoding: v2) }
    }

    @Test func unknownFlagBitsAreIgnored() throws {
        var data = try position().encoded()
        data[23] = 0x80
        #expect(try PositionPacket(decoding: data) == position())
        data[23] = 0x81
        #expect(try PositionPacket(decoding: data).state == .paused)
        data[23] = 0x83
        #expect(try PositionPacket(decoding: data).state == .paused)
        data[23] = 0x82
        #expect(try PositionPacket(decoding: data).state == .noFix)
    }

    // MARK: Name truncation

    @Test func truncatesLongAscii() {
        let name = String(repeating: "x", count: 40)
        #expect(ProfilePacket.truncatedName(name) == String(repeating: "x", count: 24))
        #expect(ProfilePacket.truncatedName("short") == "short")
    }

    @Test func truncatesAtCharacterBoundary() throws {
        let name = "Ștefănescu-Brâncoveanu Ana"
        let cut = ProfilePacket.truncatedName(name)
        #expect(name.hasPrefix(cut))
        #expect(cut.utf8.count <= 24)
        #expect(cut.utf8.count > 20)
        #expect(String(data: Data(cut.utf8), encoding: .utf8) == cut)
        let data = ProfilePacket(memberID: member, name: name).encoded()
        #expect(data.count <= ProfilePacket.maxEncodedSize)
        #expect(try ProfilePacket(decoding: data).name == cut)
    }

    @Test func dropsStraddlingEmojiWhole() {
        // 20 ASCII bytes + a thumbs-up (4 bytes) would fit, but with the skin-tone modifier (8 bytes) it does not.
        let prefix = String(repeating: "a", count: 20)
        let name = prefix + "\u{1F44D}\u{1F3FD}"
        #expect(ProfilePacket.truncatedName(name) == prefix)
    }

    @Test func emptyNameStaysEmpty() throws {
        #expect(ProfilePacket.truncatedName("") == "")
        let data = ProfilePacket(memberID: member, name: "").encoded()
        #expect(data.count == 10)
        #expect(try ProfilePacket(decoding: data).name == "")
    }

    // MARK: Slices

    @Test func decodesFromSlicesWithNonZeroStartIndex() throws {
        let junk = Data([9, 9, 9])
        let pos = try position().encoded()
        let slice = (junk + pos + junk).dropFirst(3).dropLast(3)
        #expect(slice.startIndex == 3)
        #expect(try PositionPacket(decoding: slice) == position())

        let prof = ProfilePacket(memberID: member, name: "Ioana")
        #expect(try ProfilePacket(decoding: (junk + prof.encoded()).dropFirst(3)) == prof)

        let ping = PingPacket(from: member, to: FriendID(rawValue: 5))
        #expect(try PingPacket(decoding: (junk + ping.encoded()).dropFirst(3)) == ping)
    }
}
