import CryptoKit
import Foundation

/// The content key of a signed frame (WIRE_FORMAT §6 rule 4a): the first 12 bytes of
/// SHA-256(payload), whoever sent the frame and whenever, together with the kind of frame.
/// The payload is the whole signed part, so a forged variant of a real part has another key
/// and cannot shadow it. Announcement parts, Drop Sync drops and DJ passes (WIRE_FORMAT §14)
/// are all signed this way; the kind keeps their keys apart.
struct AnnouncementContentKey: Hashable, Sendable {
    enum Kind: UInt8, Sendable {
        case announcement = 0
        case drop = 1
        case dropPass = 2

        init?(frameType: MeshFrameType) {
            switch frameType {
            case .announcement: self = .announcement
            case .drop: self = .drop
            case .dropPass: self = .dropPass
            default: return nil
            }
        }
    }

    let kind: Kind
    let high: UInt64
    let low: UInt32

    init(payload: Data, kind: Kind = .announcement) {
        self.kind = kind
        let digest = Array(SHA256.hash(data: payload))
        var high: UInt64 = 0
        for byte in digest[0..<8] { high = high << 8 | UInt64(byte) }
        var low: UInt32 = 0
        for byte in digest[8..<12] { low = low << 8 | UInt32(byte) }
        self.high = high
        self.low = low
    }

    /// The key of `frame`'s payload; nil for every frame type but `announcement`, `drop` and
    /// `dropPass`.
    init?(frame: MeshFrame) {
        guard let kind = Kind(frameType: frame.header.type) else { return nil }
        self.init(payload: frame.payload, kind: kind)
    }
}

/// The announcement parts this phone has seen (received or sent), each kept as seen for as
/// long as it can still be valid, so a part sent again in a fresh frame is never delivered
/// or relayed a second time (WIRE_FORMAT §2, rule 4a).
///
/// Each entry lives until an expiry: `unverifiedLifetime` after it was first heard, which the
/// caller extends to the part's own expiry (`issuedAt + validMinutes`) once its signature
/// verified, and which this phone's own sends refresh. Forged bytes are never verified, so
/// they cannot pin an entry for longer than `unverifiedLifetime`.
///
/// Bounded: at most `capacity` entries; past that the entry that expires first is evicted.
/// An expiry further ahead of now than `maxLifetime` (the wall clock went back) counts as
/// expired. A value type with no clock of its own: every call takes `now`.
struct AnnouncementContentRecord: Sendable {
    static let standardCapacity = 512
    /// How long a part nobody vouched for counts as seen (the old dedup lifetime).
    static let unverifiedLifetime: TimeInterval = 300
    /// No part can be valid for longer: 1440 minutes from an `issuedAt` up to 120 s ahead.
    static let maxLifetime: TimeInterval = 1440 * 60 + 120

    let capacity: Int
    private var expiries: [AnnouncementContentKey: Date] = [:]

    init(capacity: Int = Self.standardCapacity) {
        self.capacity = max(1, capacity)
    }

    /// Entries held, expired ones included until the next prune.
    var count: Int { expiries.count }

    /// Whether `key` is held and still live at `now`.
    func contains(_ key: AnnouncementContentKey, now: Date) -> Bool {
        guard let expiry = expiries[key] else { return false }
        return Self.isLive(expiry, now: now)
    }

    /// When `key` stops counting as seen; nil when it is not held or no longer live.
    func expiry(of key: AnnouncementContentKey, now: Date) -> Date? {
        guard let expiry = expiries[key], Self.isLive(expiry, now: now) else { return nil }
        return expiry
    }

    /// Keeps `key` as seen until `until` (clamped to `now + maxLifetime`). Never shortens a
    /// live entry. An `until` already past adds nothing.
    mutating func hold(_ key: AnnouncementContentKey, until: Date, now: Date) {
        let clamped = min(until, now.addingTimeInterval(Self.maxLifetime))
        if let existing = expiries[key], Self.isLive(existing, now: now) {
            if clamped > existing { expiries[key] = clamped }
            return
        }
        guard clamped > now else {
            expiries[key] = nil
            return
        }
        expiries[key] = clamped
        if expiries.count > capacity {
            prune(now: now)
        }
        while expiries.count > capacity, let first = expiries.min(by: { $0.value < $1.value })?.key {
            expiries[first] = nil
        }
    }

    mutating func prune(now: Date) {
        expiries = expiries.filter { Self.isLive($0.value, now: now) }
    }

    private static func isLive(_ expiry: Date, now: Date) -> Bool {
        expiry > now && expiry.timeIntervalSince(now) <= maxLifetime
    }
}
