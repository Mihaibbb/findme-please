import Foundation

/// "Meeting point" plaintext (frame type 0x14): 27 to 59 bytes. Carried in a sealed group
/// payload, like `PingPacket`. See docs/WIRE_FORMAT.md section 13.
///
/// | Offset | Size | Field |
/// | --- | --- | --- |
/// | 0 | 1 | `version` = 1 |
/// | 1 | 8 | `setBy` member ID: the member who set the point. A member who sends it again keeps the original setter here. |
/// | 9 | 8 | `setAt`: milliseconds since the Unix epoch, big-endian |
/// | 17 | 1 | `flags`: bit 0 = cleared (tombstone). Other bits 0. |
/// | 18 | 4 | `latitude`, signed, `round(degrees × 10^7)` |
/// | 22 | 4 | `longitude`, signed, `round(degrees × 10^7)` |
/// | 26 | 1 | `labelLength`: 0...32, equal to the bytes that follow |
/// | 27 | n | `label`, UTF-8, cut at a character boundary |
///
/// A cleared packet has latitude, longitude and `labelLength` 0.
///
/// Size limit: a frame is at most 180 bytes; header 22, group tag 8, ChaChaPoly nonce 12 and
/// Poly1305 tag 16 leave 180 - 22 - 8 - 12 - 16 = 122 bytes of plaintext (see
/// `PrecisionPacket`). The fixed fields are 27 bytes, so a 32-byte label gives 59 ≤ 122.
struct MeetingPointPacket: Equatable, Sendable {
    /// The frame type byte of this packet in a mesh frame (WIRE_FORMAT section 2).
    /// `0x13` is reserved for the precision finding packet.
    static let frameTypeByte: UInt8 = 0x14

    static let fixedSize = 27
    static let maxLabelBytes = 32
    static let maxEncodedSize = fixedSize + maxLabelBytes
    private static let version: UInt8 = 1
    private static let degreeScale = 1e7
    private static let clearedFlag: UInt8 = 1 << 0

    var setBy: FriendID
    /// Milliseconds since the Unix epoch, by the clock of the phone that set the point.
    var setAtMillis: UInt64
    var isCleared: Bool
    /// Quantised to 1e-7 degrees on the wire. (0, 0) when `isCleared`.
    var coordinate: Coordinate
    /// Already normalised (see `normalisedLabel`); empty when `isCleared`.
    var label: String

    /// A meeting point. The label is normalised with `normalisedLabel`.
    init(setBy: FriendID, setAtMillis: UInt64, coordinate: Coordinate, label: String) {
        self.setBy = setBy
        self.setAtMillis = setAtMillis
        self.isCleared = false
        self.coordinate = coordinate
        self.label = Self.normalisedLabel(label)
    }

    /// A tombstone: the point `setBy` set at `setAtMillis` (or any older one) is gone.
    static func cleared(setBy: FriendID, setAtMillis: UInt64) -> MeetingPointPacket {
        var packet = MeetingPointPacket(
            setBy: setBy, setAtMillis: setAtMillis, coordinate: Coordinate(latitude: 0, longitude: 0), label: ""
        )
        packet.isCleared = true
        return packet
    }

    /// Fails with `invalidField` for a coordinate that is not finite or is out of range.
    func encoded() throws -> Data {
        var latitude: Int32 = 0
        var longitude: Int32 = 0
        var labelBytes = Data()
        if !isCleared {
            latitude = try Self.quantise(coordinate.latitude, limit: 90)
            longitude = try Self.quantise(coordinate.longitude, limit: 180)
            labelBytes = Data(Self.normalisedLabel(label).utf8)
        }
        var writer = ByteWriter(capacity: Self.fixedSize + labelBytes.count)
        writer.write(Self.version)
        writer.write(setBy)
        writer.write(setAtMillis.bigEndianBytes)
        writer.write(isCleared ? Self.clearedFlag : 0)
        writer.write(latitude)
        writer.write(longitude)
        writer.write(UInt8(labelBytes.count))
        writer.write(labelBytes)
        return writer.data
    }

    init(decoding data: Data) throws {
        guard data.count >= Self.fixedSize, data.count <= Self.maxEncodedSize else {
            throw PacketCodingError.wrongLength
        }
        var reader = ByteReader(data)
        guard try reader.readUInt8() == Self.version else { throw PacketCodingError.unsupportedVersion }
        let setBy = try reader.readFriendID()
        guard let setAt = UInt64(bigEndianBytes: try reader.readBytes(8)) else { throw PacketCodingError.wrongLength }
        let flags = try reader.readUInt8()
        guard flags & ~Self.clearedFlag == 0 else { throw PacketCodingError.invalidField }
        let latitude = try reader.readInt32()
        let longitude = try reader.readInt32()
        let labelLength = Int(try reader.readUInt8())
        guard labelLength <= Self.maxLabelBytes, labelLength == reader.remaining else {
            throw PacketCodingError.invalidField
        }
        let labelBytes = try reader.readBytes(labelLength)
        guard let decoded = String(data: labelBytes, encoding: .utf8) else { throw PacketCodingError.invalidField }

        self.setBy = setBy
        self.setAtMillis = setAt
        if flags & Self.clearedFlag != 0 {
            guard latitude == 0, longitude == 0, labelLength == 0 else { throw PacketCodingError.invalidField }
            isCleared = true
            coordinate = Coordinate(latitude: 0, longitude: 0)
            label = ""
        } else {
            let lat = Double(latitude) / Self.degreeScale
            let lon = Double(longitude) / Self.degreeScale
            guard abs(lat) <= 90, abs(lon) <= 180 else { throw PacketCodingError.invalidField }
            isCleared = false
            coordinate = Coordinate(latitude: lat, longitude: lon)
            label = Self.normalisedLabel(decoded)
        }
    }

    // MARK: - Coordinates

    /// `round(degrees × 10^7)`, or `nil` when `degrees` is not finite or beyond `limit`.
    static func e7(_ degrees: Double, limit: Double) -> Int32? {
        guard degrees.isFinite, abs(degrees) <= limit else { return nil }
        return Int32((degrees * degreeScale).rounded())
    }

    static func degrees(e7 value: Int32) -> Double {
        Double(value) / degreeScale
    }

    private static func quantise(_ degrees: Double, limit: Double) throws -> Int32 {
        guard let value = e7(degrees, limit: limit) else { throw PacketCodingError.invalidField }
        return value
    }

    // MARK: - Label

    /// What a label becomes on the wire, on encode and on decode: control characters, line and
    /// paragraph separators and bidirectional overrides are dropped, white space at either end
    /// is trimmed, and the rest is cut at a Character (grapheme) boundary so that its UTF-8
    /// encoding fits in 32 bytes. Idempotent.
    static func normalisedLabel(_ label: String) -> String {
        var kept = String.UnicodeScalarView()
        for scalar in label.unicodeScalars where !isDropped(scalar) { kept.append(scalar) }
        let trimmed = String(kept).trimmingCharacters(in: .whitespacesAndNewlines)

        var used = 0
        var end = trimmed.startIndex
        for index in trimmed.indices {
            let size = trimmed[index].utf8.count
            if used + size > maxLabelBytes { break }
            used += size
            end = trimmed.index(after: index)
        }
        return String(trimmed[..<end]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func isDropped(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .control, .lineSeparator, .paragraphSeparator:
            return true
        default:
            break
        }
        switch scalar.value {
        case 0x061C, 0x200E, 0x200F, 0x202A...0x202E, 0x2066...0x2069:
            return true // bidirectional marks and overrides
        default:
            return false
        }
    }
}
