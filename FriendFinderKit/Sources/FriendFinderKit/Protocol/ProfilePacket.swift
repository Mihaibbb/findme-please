import Foundation

/// "Profile" plaintext (0x11): 10 to 34 bytes. See docs/WIRE_FORMAT.md section 5.
struct ProfilePacket: Equatable, Sendable {
    static let maxNameBytes = 24
    static let maxEncodedSize = 34
    private static let version: UInt8 = 1
    private static let headerSize = 10

    var memberID: FriendID
    var name: String

    init(memberID: FriendID, name: String) {
        self.memberID = memberID
        self.name = name
    }

    /// The name is truncated with `truncatedName`, so the result is always valid.
    func encoded() -> Data {
        let nameBytes = Data(Self.truncatedName(name).utf8)
        var writer = ByteWriter(capacity: Self.headerSize + nameBytes.count)
        writer.write(Self.version)
        writer.write(memberID)
        writer.write(UInt8(nameBytes.count))
        writer.write(nameBytes)
        return writer.data
    }

    init(decoding data: Data) throws {
        guard data.count >= Self.headerSize, data.count <= Self.maxEncodedSize else {
            throw PacketCodingError.wrongLength
        }
        var reader = ByteReader(data)
        guard try reader.readUInt8() == Self.version else { throw PacketCodingError.unsupportedVersion }
        let id = try reader.readFriendID()
        let nameLength = Int(try reader.readUInt8())
        guard nameLength <= Self.maxNameBytes, nameLength == reader.remaining else {
            throw PacketCodingError.invalidField
        }
        let nameBytes = try reader.readBytes(nameLength)
        guard let decoded = String(data: nameBytes, encoding: .utf8) else {
            throw PacketCodingError.invalidField
        }
        memberID = id
        name = decoded
    }

    /// Longest prefix of `name` whose UTF-8 encoding fits in 24 bytes, cut at a Character (grapheme) boundary.
    static func truncatedName(_ name: String) -> String {
        var used = 0
        var end = name.startIndex
        for index in name.indices {
            let size = name[index].utf8.count
            if used + size > maxNameBytes { break }
            used += size
            end = name.index(after: index)
        }
        return String(name[..<end])
    }
}
