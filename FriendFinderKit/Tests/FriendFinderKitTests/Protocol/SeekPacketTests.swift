import Foundation
import Testing
@testable import FriendFinderKit

private let seeker = FriendID(rawValue: 0x0102_0304_0506_0708)
private let sought = FriendID(rawValue: 0x1112_1314_1516_1718)

@Suite struct SeekPacketTests {
    @Test func vectors() throws {
        let seeking = SeekPacket(from: seeker, to: sought, kind: .seeking, nonce: 0xA1B2_C3D4)
        #expect(seeking.encoded() == Data(hex: "01" + "0102030405060708" + "1112131415161718" + "01" + "a1b2c3d4"))
        let seen = SeekPacket(from: sought, to: seeker, kind: .seen, nonce: 0xA1B2_C3D4)
        #expect(seen.encoded() == Data(hex: "01" + "1112131415161718" + "0102030405060708" + "02" + "a1b2c3d4"))
        let stopped = SeekPacket(from: seeker, to: sought, kind: .stopped, nonce: 0)
        #expect(stopped.encoded() == Data(hex: "01" + "0102030405060708" + "1112131415161718" + "03" + "00000000"))
        for packet in [seeking, seen, stopped] {
            #expect(try SeekPacket(decoding: packet.encoded()) == packet)
            #expect(try SeekPacket(decoding: packet.encoded().offsetSlice) == packet)
        }
    }

    @Test func sizeAndFrameTypeAreFixed() {
        #expect(SeekPacket.encodedSize == 22)
        #expect(SeekPacket(from: seeker, to: sought, kind: .seeking, nonce: 1).encoded().count == 22)
        #expect(SeekPacket.frameTypeByte == 0x15)
        #expect(MeshFrameType.seek.rawValue == SeekPacket.frameTypeByte)
        #expect(22 + 58 <= 180)
    }

    @Test func badPacketsAreRejected() {
        let good = SeekPacket(from: seeker, to: sought, kind: .seeking, nonce: 5).encoded()
        #expect(throws: PacketCodingError.wrongLength) { try SeekPacket(decoding: good.dropLast()) }
        #expect(throws: PacketCodingError.wrongLength) { try SeekPacket(decoding: good + Data([0])) }
        #expect(throws: PacketCodingError.wrongLength) { try SeekPacket(decoding: Data()) }
        var wrongVersion = good
        wrongVersion[0] = 2
        #expect(throws: PacketCodingError.unsupportedVersion) { try SeekPacket(decoding: wrongVersion) }
        for kind: UInt8 in [0, 4, 0xff] {
            var bad = good
            bad[17] = kind
            #expect(throws: PacketCodingError.invalidField) { try SeekPacket(decoding: bad) }
        }
    }

    @Test func aSeekFrameIsAGroupFrameAndRoundTripsThroughTheSealer() throws {
        #expect(MeshFrameType.seek.isGroupFrame)
        let key = GroupKey.generate()
        let packet = SeekPacket(from: seeker, to: sought, kind: .seen, nonce: 77)
        let frame = try sealedFrame(.seek(packet), key: key, sentAtMillis: 1_797_076_800_000)
        #expect(frame.encoded().count == 80)
        #expect(PacketSealer.open(frame, cipher: GroupCipher(key: key)) == .packet(.seek(packet)))
        #expect(PacketSealer.open(frame, cipher: GroupCipher(key: GroupKey.generate())) == .notOurGroup)
        #expect(GroupPacket.seek(packet).memberID == seeker)
    }
}
