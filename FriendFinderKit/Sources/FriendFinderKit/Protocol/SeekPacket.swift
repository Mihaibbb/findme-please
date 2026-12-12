import Foundation

/// "Seek" plaintext (frame type 0x15): 22 bytes. Carried in a sealed group payload, like
/// `PingPacket`. See docs/WIRE_FORMAT.md section 14.
///
/// | Offset | Size | Field |
/// | --- | --- | --- |
/// | 0 | 1 | `version` = 1 |
/// | 1 | 8 | `from` member ID |
/// | 9 | 8 | `to` member ID |
/// | 17 | 1 | `kind`: 1 seeking, 2 seen, 3 stopped |
/// | 18 | 4 | `nonce`: random per search, chosen by the seeker, copied into "seen" and "stopped" |
///
/// `from` is the member who built the packet: the seeker for kinds 1 and 3, the sought member
/// for kind 2 (who saw the notice). `to` is the other one. Size: 22 plus the 58 bytes of frame
/// overhead gives an 80-byte frame, far inside the 180 limit.
struct SeekPacket: Equatable, Sendable {
    /// The frame type byte of this packet in a mesh frame (WIRE_FORMAT section 2).
    static let frameTypeByte: UInt8 = 0x15

    enum Kind: UInt8, Sendable {
        /// "I am looking for you." Sent as a burst when the search starts, then every 15 s.
        case seeking = 1
        /// "I saw that you are looking for me." Sent by the sought member, same nonce.
        case seen = 2
        /// "I am not looking for you any more." Sent by the seeker, same nonce.
        case stopped = 3
    }

    static let encodedSize = 22
    private static let version: UInt8 = 1

    var from: FriendID
    var to: FriendID
    var kind: Kind
    var nonce: UInt32

    init(from: FriendID, to: FriendID, kind: Kind, nonce: UInt32) {
        self.from = from
        self.to = to
        self.kind = kind
        self.nonce = nonce
    }

    func encoded() -> Data {
        var writer = ByteWriter(capacity: Self.encodedSize)
        writer.write(Self.version)
        writer.write(from)
        writer.write(to)
        writer.write(kind.rawValue)
        writer.write(nonce)
        return writer.data
    }

    init(decoding data: Data) throws {
        guard data.count == Self.encodedSize else { throw PacketCodingError.wrongLength }
        var reader = ByteReader(data)
        guard try reader.readUInt8() == Self.version else { throw PacketCodingError.unsupportedVersion }
        from = try reader.readFriendID()
        to = try reader.readFriendID()
        guard let kind = Kind(rawValue: try reader.readUInt8()) else { throw PacketCodingError.invalidField }
        self.kind = kind
        nonce = try reader.readUInt32()
    }
}
