import Foundation
import Testing
@testable import FriendFinderKit

@Suite struct InternetPacketTests {
    private let sentAt = Date(timeIntervalSince1970: 1_797_076_800.123)

    @Test(arguments: [MeshFrameType.position, .profile, .ping], [false, true])
    func roundTripsEveryGroupFrameType(type: MeshFrameType, bridged: Bool) throws {
        let original = CourierFixture.frame(type, sentAt: sentAt, seed: 3, ttl: 7)
        let packet = InternetPacket.encode(frame: original, bridged: bridged)

        #expect(packet.count == 1 + original.encoded().count)
        #expect(packet[packet.startIndex] == (bridged ? 0x01 : 0x00))

        let decoded = try InternetPacket.decode(packet)
        #expect(decoded.bridged == bridged)
        #expect(decoded.frame == CourierFixture.fetched(original))
        #expect(decoded.frame.groupTag == CourierFixture.groupA)
        #expect(decoded.frame.payload == original.payload)
    }

    @Test(arguments: [UInt8(0), 1, 6, 7, 255])
    func ttlIsZeroOnTheWireWhateverTheInput(ttl: UInt8) throws {
        let frame = CourierFixture.frame(.position, sentAt: sentAt, ttl: ttl)
        let packet = InternetPacket.encode(frame: frame, bridged: false)
        #expect(packet[packet.startIndex + 1 + MeshFrameHeader.Offset.ttl] == 0)
        #expect(try InternetPacket.decode(packet).frame.header.ttl == 0)
    }

    @Test func decodeForcesTTLToZeroEvenIfTheWireCarriesOne() throws {
        let frame = CourierFixture.frame(.profile, sentAt: sentAt)
        let packet = Data([0]) + frame.encoded()
        #expect(packet[1 + MeshFrameHeader.Offset.ttl] == 7)
        #expect(try InternetPacket.decode(packet).frame.header.ttl == 0)
    }

    @Test func handBuiltVectorFromTheWireFormatHeader() throws {
        // WIRE_FORMAT §9 header (position, ttl 7, sentAt 1797076800123, length 60, sender
        // a1..a8) with the §9 tag and sealed box; §7: flags byte, then the frame with ttl 0.
        let header = MeshFrameHeader(
            type: .position,
            ttl: 7,
            sentAtMillis: 1_797_076_800_123,
            payloadLength: 60,
            senderID: SessionID(rawValue: 0xa1a2_a3a4_a5a6_a7a8)
        )
        let payload = Data(hex:
            "607bc2a093c83ad6"
            + "000000000000000000000000"
            + "62d197aa2cd4331c6d6013f775ec1e1a32fa00ef0ff88b15"
            + "adca72b3a1388608d1c8f538593d03dd"
        )
        let frame = MeshFrame(header: header, payload: payload)
        let expectedFrameHex = "011000000001a26a1fd27b00003ca1a2a3a4a5a6a7a8" + payload.hex

        #expect(InternetPacket.encode(frame: frame, bridged: false).hex == "00" + expectedFrameHex)
        #expect(InternetPacket.encode(frame: frame, bridged: true).hex == "01" + expectedFrameHex)

        let decoded = try InternetPacket.decode(Data(hex: "01" + expectedFrameHex).offsetSlice)
        #expect(decoded.bridged)
        #expect(decoded.frame.header.sentAtMillis == 1_797_076_800_123)
        #expect(decoded.frame.header.senderID == SessionID(rawValue: 0xa1a2_a3a4_a5a6_a7a8))
        #expect(decoded.frame.groupTag == GroupTag(rawValue: 0x607b_c2a0_93c8_3ad6))
        #expect(decoded.frame.payload == payload)
    }

    @Test(arguments: [UInt8(0x02), 0x80, 0xfe])
    func unknownFlagBitsAreIgnored(flags: UInt8) throws {
        let frame = CourierFixture.frame(.ping, sentAt: sentAt)
        let notBridged = try InternetPacket.decode(Data([flags]) + frame.encoded())
        #expect(!notBridged.bridged)
        #expect(notBridged.frame == CourierFixture.fetched(frame))
        let bridged = try InternetPacket.decode(Data([flags | 0x01]) + frame.encoded())
        #expect(bridged.bridged)
    }

    @Test func rejectsEmptyData() {
        #expect(throws: InternetPacket.DecodeError.empty) { try InternetPacket.decode(Data()) }
    }

    @Test func rejectsTruncatedData() {
        let packet = InternetPacket.encode(frame: CourierFixture.frame(.position, sentAt: sentAt), bridged: false)
        #expect(throws: InternetPacket.DecodeError.malformedFrame(.lengthMismatch)) {
            try InternetPacket.decode(packet.dropLast())
        }
        #expect(throws: InternetPacket.DecodeError.malformedFrame(.tooShort)) {
            try InternetPacket.decode(packet.prefix(1 + MeshFrameHeader.encodedSize - 1))
        }
        #expect(throws: InternetPacket.DecodeError.malformedFrame(.tooShort)) {
            try InternetPacket.decode(Data([0]))
        }
    }

    @Test func rejectsWrongLength() {
        let packet = InternetPacket.encode(frame: CourierFixture.frame(.profile, sentAt: sentAt), bridged: true)
        #expect(throws: InternetPacket.DecodeError.malformedFrame(.lengthMismatch)) {
            try InternetPacket.decode(packet + Data([0]))
        }
        var lying = packet
        lying[1 + MeshFrameHeader.Offset.payloadLength + 1] &+= 1
        #expect(throws: InternetPacket.DecodeError.malformedFrame(.lengthMismatch)) {
            try InternetPacket.decode(lying)
        }
        let oversized = Data([0]) + CourierFixture.frame(.position, sentAt: sentAt).encoded() + Data(count: 200)
        #expect(throws: InternetPacket.DecodeError.malformedFrame(.tooLong)) {
            try InternetPacket.decode(oversized)
        }
    }

    @Test func rejectsOtherMalformedFrames() {
        let frame = CourierFixture.frame(.position, sentAt: sentAt).encoded()
        var badVersion = Data([0]) + frame
        badVersion[1 + MeshFrameHeader.Offset.version] = 2
        #expect(throws: InternetPacket.DecodeError.malformedFrame(.unsupportedVersion)) {
            try InternetPacket.decode(badVersion)
        }
        var badType = Data([0]) + frame
        badType[1 + MeshFrameHeader.Offset.type] = 0x7f
        #expect(throws: InternetPacket.DecodeError.malformedFrame(.unknownType)) {
            try InternetPacket.decode(badType)
        }
        var badFlags = Data([0]) + frame
        badFlags[1 + MeshFrameHeader.Offset.flags] = 1
        #expect(throws: InternetPacket.DecodeError.malformedFrame(.nonZeroFlags)) {
            try InternetPacket.decode(badFlags)
        }
    }

    @Test func rejectsHello() {
        let hello = CourierFixture.frame(.hello, sentAt: sentAt)
        #expect(throws: InternetPacket.DecodeError.hello) {
            try InternetPacket.decode(Data([0]) + hello.encoded())
        }
        // Even a hello padded with a tag-sized payload.
        var padded = hello
        padded.payload = CourierFixture.groupA.bytes
        padded.header.payloadLength = 8
        #expect(throws: InternetPacket.DecodeError.hello) {
            try InternetPacket.decode(Data([1]) + padded.encoded())
        }
    }

    @Test func rejectsAGroupFrameWithoutATag() {
        let short = MeshFrame(
            header: MeshFrameHeader(type: .position, ttl: 0, sentAtMillis: 1, payloadLength: 7, senderID: CourierFixture.senderA),
            payload: Data(repeating: 0xab, count: 7)
        )
        #expect(throws: InternetPacket.DecodeError.missingGroupTag) {
            try InternetPacket.decode(InternetPacket.encode(frame: short, bridged: false))
        }
    }

    @Test func encodeTakesTheLengthFieldFromThePayload() throws {
        var frame = CourierFixture.frame(.profile, sentAt: sentAt)
        frame.header.payloadLength = 3
        let decoded = try InternetPacket.decode(InternetPacket.encode(frame: frame, bridged: false))
        #expect(decoded.frame.payload == frame.payload)
        #expect(Int(decoded.frame.header.payloadLength) == frame.payload.count)
    }
}
