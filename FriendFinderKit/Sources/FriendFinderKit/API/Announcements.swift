import Foundation

// Organizer announcements: a short text from the organizer (a schedule change, a weather
// warning) that reaches every phone with the app, phone to phone over Bluetooth when there
// is no signal and through the backend when there is. Every announcement is signed with the
// organizer's Ed25519 key and verified by every phone before it is shown or relayed, so it
// cannot be forged by anyone who relays it.

/// What an announcement is about. The raw value is the `kind` byte on the wire.
public enum AnnouncementKind: UInt8, Sendable, CaseIterable {
    /// General information.
    case information = 0
    /// A change to the programme, such as a headliner's new start time.
    case scheduleChange = 1
    /// A weather warning.
    case weather = 2
    /// Something everyone must see at once.
    case urgent = 3
}

/// One verified, complete organizer announcement.
public struct Announcement: Sendable, Equatable, Identifiable {
    /// How far in the future `issuedAt` may lie and the announcement still count as valid,
    /// to absorb clock differences between the organizer's phone and this one.
    static let clockSkewTolerance: TimeInterval = 120

    /// Random, chosen by the organizer's phone; the same in every part on the wire.
    public let id: UInt64
    public let kind: AnnouncementKind
    /// The full text, at most 304 UTF-8 bytes.
    public let text: String
    /// When the organizer signed it (whole seconds).
    public let issuedAt: Date
    /// `issuedAt` plus the validity the organizer chose (1 minute to 24 hours).
    public let expiresAt: Date

    public init(id: UInt64, kind: AnnouncementKind, text: String, issuedAt: Date, expiresAt: Date) {
        self.id = id
        self.kind = kind
        self.text = text
        self.issuedAt = issuedAt
        self.expiresAt = expiresAt
    }

    /// `id` as 16 lowercase hex characters, the form the backend uses.
    public var idHex: String { id.hexString }

    /// Whether the announcement should be shown at `date`: from 120 s before `issuedAt`
    /// (clock skew) up to, but not including, `expiresAt`.
    public func isValid(at date: Date) -> Bool {
        date >= issuedAt.addingTimeInterval(-Self.clockSkewTolerance) && date < expiresAt
    }
}

/// Why an announcement could not be created.
public enum AnnouncementError: Error, Sendable, Equatable {
    /// This phone does not hold the organizer credentials.
    case notOrganizer
    /// The text is longer than 304 UTF-8 bytes, or cannot be cut into at most 4 parts.
    case textTooLong
    /// The text is empty once surrounding whitespace is trimmed.
    case emptyText
    /// The validity is outside 1...1440 minutes, or the issue time cannot be represented.
    case invalidDuration
}
