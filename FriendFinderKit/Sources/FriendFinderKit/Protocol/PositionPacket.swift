import Foundation

/// "Position" plaintext (0x10): 24 bytes. See docs/WIRE_FORMAT.md section 5.
struct PositionPacket: Equatable, Sendable {
    static let encodedSize = 24
    private static let version: UInt8 = 1
    private static let unknown: UInt8 = 255
    private static let degreeScale = 1e7
    private static let pausedFlag: UInt8 = 1 << 0
    private static let noFixFlag: UInt8 = 1 << 1

    struct Fix: Equatable, Sendable {
        var time: Date              // whole seconds on the wire
        var coordinate: Coordinate  // quantised to 1e-7 degrees on the wire
        var accuracyMeters: UInt8?  // nil = unknown (255 on the wire); a value of 255 clamps to 254

        init(time: Date, coordinate: Coordinate, accuracyMeters: UInt8?) {
            self.time = time
            self.coordinate = coordinate
            self.accuracyMeters = accuracyMeters
        }
    }

    enum State: Equatable, Sendable {
        case fix(Fix)
        case noFix      // flags bit 1, or no flag and fixTime 0
        case paused     // flags bit 0 (wins if both bits are set)
    }

    var memberID: FriendID
    var state: State
    var battery: UInt8?             // percent; nil = unknown (255); values 101...255 clamp to 100

    init(memberID: FriendID, state: State, battery: UInt8?) {
        self.memberID = memberID
        self.state = state
        self.battery = battery
    }

    func encoded() throws -> Data {
        var time: UInt32 = 0
        var latitude: Int32 = 0
        var longitude: Int32 = 0
        var accuracy = Self.unknown
        var flags: UInt8 = 0

        switch state {
        case .paused:
            flags = Self.pausedFlag
        case .noFix:
            flags = Self.noFixFlag
        case .fix(let fix):
            let seconds = fix.time.timeIntervalSince1970.rounded(.down)
            guard seconds.isFinite, seconds >= 0, seconds <= Double(UInt32.max) else {
                throw PacketCodingError.invalidField
            }
            time = UInt32(seconds)
            latitude = try Self.quantise(fix.coordinate.latitude, limit: 90)
            longitude = try Self.quantise(fix.coordinate.longitude, limit: 180)
            if let meters = fix.accuracyMeters {
                accuracy = min(meters, 254)
            }
        }

        var writer = ByteWriter(capacity: Self.encodedSize)
        writer.write(Self.version)
        writer.write(memberID)
        writer.write(time)
        writer.write(latitude)
        writer.write(longitude)
        writer.write(accuracy)
        writer.write(battery.map { min($0, 100) } ?? Self.unknown)
        writer.write(flags)
        return writer.data
    }

    init(decoding data: Data) throws {
        guard data.count == Self.encodedSize else { throw PacketCodingError.wrongLength }
        var reader = ByteReader(data)
        guard try reader.readUInt8() == Self.version else { throw PacketCodingError.unsupportedVersion }
        let id = try reader.readFriendID()
        let time = try reader.readUInt32()
        let latitude = try reader.readInt32()
        let longitude = try reader.readInt32()
        let accuracy = try reader.readUInt8()
        let rawBattery = try reader.readUInt8()
        let flags = try reader.readUInt8()

        memberID = id
        battery = rawBattery == Self.unknown ? nil : min(rawBattery, 100)

        if flags & Self.pausedFlag != 0 {
            state = .paused
        } else if flags & Self.noFixFlag != 0 || time == 0 {
            // A fix with fixTime 0 would show as a position from 1970: treat it as none.
            state = .noFix
        } else {
            let lat = Double(latitude) / Self.degreeScale
            let lon = Double(longitude) / Self.degreeScale
            guard abs(lat) <= 90, abs(lon) <= 180 else { throw PacketCodingError.invalidField }
            state = .fix(Fix(
                time: Date(timeIntervalSince1970: TimeInterval(time)),
                coordinate: Coordinate(latitude: lat, longitude: lon),
                accuracyMeters: accuracy == Self.unknown ? nil : accuracy
            ))
        }
    }

    private static func quantise(_ degrees: Double, limit: Double) throws -> Int32 {
        guard degrees.isFinite, abs(degrees) <= limit else { throw PacketCodingError.invalidField }
        return Int32((degrees * degreeScale).rounded())
    }
}
