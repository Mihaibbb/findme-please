import Foundation
import Testing
@testable import FriendFinderKit

@Suite struct MeshFrameTests {
    private let vectorSender = SessionID(rawValue: 0xa1a2_a3a4_a5a6_a7a8)

    private func frame(type: MeshFrameType, ttl: UInt8 = 7, payloadSize: Int) -> MeshFrame {
        let payload = Data((0..<payloadSize).map { UInt8(truncatingIfNeeded: $0 &* 7 &+ 3) })
        return MeshFrame(
            header: MeshFrameHeader(
                type: type,
                ttl: ttl,
                sentAtMillis: 1_797_076_800_123,
                payloadLength: UInt16(payloadSize),
                senderID: vectorSender
            ),
            payload: payload
        )
    }

    @Test func headerMatchesWireFormatVector() throws {
        // WIRE_FORMAT §9: position, ttl 7, sentAt 1797076800123, payload length 60, sender a1..a8.
        let encoded = frame(type: .position, payloadSize: 60).encoded()
        #expect(encoded.prefix(MeshFrameHeader.encodedSize).hex == "011007000001a26a1fd27b00003ca1a2a3a4a5a6a7a8")
        #expect(encoded.count == 82)
        let decoded = try MeshFrame(decoding: encoded)
        #expect(decoded.header.sentAt == Date(timeIntervalSince1970: 1_797_076_800.123))
    }

    @Test(arguments: [
        (MeshFrameType.hello, 0),
        (MeshFrameType.position, 60),
        (MeshFrameType.profile, 56),
        (MeshFrameType.profile, 80),
        (MeshFrameType.ping, 53),
    ])
    func roundTrips(type: MeshFrameType, payloadSize: Int) throws {
        let original = frame(type: type, ttl: type == .hello ? 0 : 7, payloadSize: payloadSize)
        let decoded = try MeshFrame(decoding: original.encoded())
        #expect(decoded == original)
        #expect(decoded.encoded() == original.encoded())
    }

    @Test func everyTypeRoundTrips() throws {
        for type in MeshFrameType.allCases {
            let original = frame(type: type, payloadSize: type == .hello ? 0 : 40)
            #expect(try MeshFrame(decoding: original.encoded()) == original)
        }
    }

    @Test func groupTagAndSealedBoxSplitThePayload() {
        let tag = GroupTag(rawValue: 0x0102_0304_0506_0708)
        let box = Data(repeating: 0xcd, count: 40)
        let payload = tag.bytes + box
        let header = MeshFrameHeader(type: .ping, ttl: 7, sentAtMillis: 1, payloadLength: UInt16(payload.count), senderID: vectorSender)
        let frame = MeshFrame(header: header, payload: payload)
        #expect(frame.groupTag == tag)
        #expect(frame.sealedBox == box)

        let hello = MeshFrame(header: MeshFrameHeader(type: .hello, ttl: 0, sentAtMillis: 1, payloadLength: 0, senderID: vectorSender), payload: Data())
        #expect(hello.groupTag == nil)
        #expect(hello.sealedBox == nil)

        let short = MeshFrame(header: MeshFrameHeader(type: .position, ttl: 7, sentAtMillis: 1, payloadLength: 7, senderID: vectorSender), payload: Data(count: 7))
        #expect(short.groupTag == nil)
        #expect(short.sealedBox == nil)
    }

    @Test func authenticatedDataIsHeaderWithZeroTTLThenTag() {
        let tag = GroupTag(rawValue: 0x1122_3344_5566_7788)
        let frame = frame(type: .position, payloadSize: 60)
        var expected = Data(hex: "011007000001a26a1fd27b00003ca1a2a3a4a5a6a7a8")
        expected[2] = 0
        expected.append(tag.bytes)

        let aad = frame.header.authenticatedData(with: tag)
        #expect(aad == expected)
        #expect(aad.count == 30)

        var relayed = frame.header
        relayed.ttl = 3
        #expect(relayed.authenticatedData(with: tag) == aad)
    }

    @Test func rejectsTooShort() {
        let bytes = frame(type: .hello, payloadSize: 0).encoded().prefix(21)
        #expect(throws: MeshFrameError.tooShort) { try MeshFrame(decoding: Data(bytes)) }
    }

    @Test func maxSizeIsInclusive() throws {
        let largest = frame(type: .profile, payloadSize: MeshFrame.maxEncodedSize - MeshFrameHeader.encodedSize)
        #expect(largest.encoded().count == 180)
        #expect(try MeshFrame(decoding: largest.encoded()) == largest)

        let tooLarge = frame(type: .profile, payloadSize: 181 - MeshFrameHeader.encodedSize)
        #expect(tooLarge.encoded().count == 181)
        #expect(throws: MeshFrameError.tooLong) { try MeshFrame(decoding: tooLarge.encoded()) }
    }

    @Test func rejectsOtherVersions() {
        var bytes = frame(type: .position, payloadSize: 60).encoded()
        for version: UInt8 in [0, 2, 0xff] {
            bytes[0] = version
            #expect(throws: MeshFrameError.unsupportedVersion) { try MeshFrame(decoding: bytes) }
        }
    }

    @Test func rejectsUnknownType() {
        var bytes = frame(type: .position, payloadSize: 60).encoded()
        for type: UInt8 in [0x00, 0x02, 0x16, 0x7f, 0xff] {
            bytes[1] = type
            #expect(throws: MeshFrameError.unknownType) { try MeshFrame(decoding: bytes) }
        }
    }

    @Test func rejectsNonZeroFlags() {
        var bytes = frame(type: .position, payloadSize: 60).encoded()
        for flags: UInt8 in [0x01, 0x02, 0x04, 0x80] {
            bytes[11] = flags
            #expect(throws: MeshFrameError.nonZeroFlags) { try MeshFrame(decoding: bytes) }
        }
    }

    @Test func rejectsLengthMismatch() {
        let bytes = frame(type: .position, payloadSize: 60).encoded()
        #expect(throws: MeshFrameError.lengthMismatch) { try MeshFrame(decoding: bytes.dropLast()) }
        #expect(throws: MeshFrameError.lengthMismatch) { try MeshFrame(decoding: bytes + Data([0])) }
    }

    @Test func decodesFromASliceWithNonZeroStartIndex() throws {
        let original = frame(type: .ping, payloadSize: 53)
        let buffer = Data([0xee, 0xee, 0xee]) + original.encoded() + Data([0xee])
        let slice = buffer[3..<(buffer.count - 1)]
        #expect(slice.startIndex == 3)
        let decoded = try MeshFrame(decoding: slice)
        #expect(decoded == original)
        #expect(decoded.payload.startIndex == 0)
    }

    @Test func sessionIDBytes() {
        let id = SessionID(rawValue: 0x0102_0304_0506_0708)
        #expect(id.bytes == Data([1, 2, 3, 4, 5, 6, 7, 8]))
        #expect(SessionID(bytes: id.bytes) == id)
        #expect(SessionID(bytes: Data([1, 2, 3])) == nil)
        #expect(id.description == "0102030405060708")
    }
}
