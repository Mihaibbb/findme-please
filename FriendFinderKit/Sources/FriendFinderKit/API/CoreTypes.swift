import Foundation

/// A WGS-84 position in degrees.
public struct Coordinate: Sendable, Hashable {
    public let latitude: Double
    public let longitude: Double

    public init(latitude: Double, longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }
}

/// A member of a group. Random, generated when the member creates or joins the group.
/// On the wire it is 8 big-endian bytes (see docs/WIRE_FORMAT.md).
public struct FriendID: Sendable, Hashable, CustomStringConvertible {
    public static let byteCount = 8

    public let rawValue: UInt64

    public init(rawValue: UInt64) {
        self.rawValue = rawValue
    }

    /// Fails unless `bytes` holds exactly 8 bytes.
    public init?(bytes: Data) {
        guard let value = UInt64(bigEndianBytes: bytes) else { return nil }
        self.rawValue = value
    }

    public static func random() -> FriendID {
        FriendID(rawValue: UInt64.random(in: UInt64.min...UInt64.max))
    }

    public var bytes: Data { rawValue.bigEndianBytes }

    public var description: String { rawValue.hexString }
}

/// Identifies a group to relays and bridges without revealing its key or members.
/// Derived from the group key; 8 big-endian bytes on the wire.
public struct GroupTag: Sendable, Hashable, CustomStringConvertible {
    public static let byteCount = 8

    public let rawValue: UInt64

    public init(rawValue: UInt64) {
        self.rawValue = rawValue
    }

    /// Fails unless `bytes` holds exactly 8 bytes.
    public init?(bytes: Data) {
        guard let value = UInt64(bigEndianBytes: bytes) else { return nil }
        self.rawValue = value
    }

    public var bytes: Data { rawValue.bigEndianBytes }

    /// 16 lowercase hex characters.
    public var hexString: String { rawValue.hexString }

    public var description: String { hexString }
}

extension UInt64 {
    init?(bigEndianBytes bytes: Data) {
        guard bytes.count == 8 else { return nil }
        self = bytes.reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
    }

    var bigEndianBytes: Data {
        var value = bigEndian
        return Data(bytes: &value, count: 8)
    }

    var hexString: String {
        let hex = String(self, radix: 16)
        return String(repeating: "0", count: 16 - hex.count) + hex
    }
}

/// What one member shows another, as a QR code, to let them into the group.
/// The QR text form and its parsing live in `Crypto/GroupInvite+QR.swift`.
public struct GroupInvite: Sendable, Equatable {
    /// The 32-byte group key. Never log it and never send it anywhere but the QR code.
    let groupKey: Data

    /// Name of the member who showed the invite, for "You joined Ana's group".
    public let inviterName: String

    init(groupKey: Data, inviterName: String) {
        self.groupKey = groupKey
        self.inviterName = inviterName
    }
}

/// Printing, dumping or mirroring an invite never shows the group key: `print`,
/// `dump`, the debugger and `Mirror`-based loggers see `<redacted>` in its place.
extension GroupInvite: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    private static let redactedKey = "<redacted>"

    public var description: String {
        "GroupInvite(inviterName: \(String(reflecting: inviterName)), groupKey: \(Self.redactedKey))"
    }

    public var debugDescription: String {
        description
    }

    public var customMirror: Mirror {
        Mirror(
            self,
            children: ["inviterName": inviterName, "groupKey": Self.redactedKey],
            displayStyle: .struct
        )
    }
}

public enum FriendFinderError: Error, Sendable, Equatable {
    /// The scanned text is not a valid invite.
    case invalidInvite
    /// The operation needs a group, and this phone is in none.
    case noGroup
    /// Bluetooth permission was refused.
    case bluetoothUnauthorized
    /// Location permission was refused.
    case locationUnauthorized
}
