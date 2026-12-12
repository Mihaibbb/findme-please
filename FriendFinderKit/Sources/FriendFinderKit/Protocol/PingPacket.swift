import Foundation

/// "Ping" plaintext (0x12): 17 bytes. See docs/WIRE_FORMAT.md section 5.
struct PingPacket: Equatable, Sendable {
    static let encodedSize = 17
    private static let version: UInt8 = 1

    var from: FriendID
    var to: FriendID

    func encoded() -> Data {
        var writer = ByteWriter(capacity: Self.encodedSize)
        writer.write(Self.version)
        writer.write(from)
        writer.write(to)
        return writer.data
    }

    init(from: FriendID, to: FriendID) {
        self.from = from
        self.to = to
    }

    init(decoding data: Data) throws {
        guard data.count == Self.encodedSize else { throw PacketCodingError.wrongLength }
        var reader = ByteReader(data)
        guard try reader.readUInt8() == Self.version else { throw PacketCodingError.unsupportedVersion }
        from = try reader.readFriendID()
        to = try reader.readFriendID()
    }
}
