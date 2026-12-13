import Foundation

// Drop Sync: at a moment chosen by the DJ (or the organizer), every phone running the app
// lights up at the same instant in the same colour: full-screen colour, torch, a vibration.
// No internet is needed: the drop travels phone to phone over the Bluetooth mesh.
//
// A drop carries the wall-clock time at which to light up (`fireAt`), not "now", so phones
// that hear it with different delays still light up together. Every drop is signed: either
// by the organizer's key, or by a DJ key the organizer signed a pass for (WIRE_FORMAT §19).
// A phone shows a drop only once its signature verifies.
//
// The SDK decides which drops are valid and when; lighting the screen, the torch and the
// haptics is the host app's job (the demo app has one implementation in `Sources/DropSync`).

/// An sRGB colour, one byte per channel, as carried on the wire.
public struct DropColor: Sendable, Hashable {
    public let red: UInt8
    public let green: UInt8
    public let blue: UInt8

    public init(red: UInt8, green: UInt8, blue: UInt8) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    /// Parses `#RRGGBB` or `RRGGBB`, either case; anything else is `nil`.
    public init?(hex: String) {
        var text = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("#") { text.removeFirst() }
        guard text.utf8.count == 6, text.allSatisfy(\.isHexDigit), let value = UInt32(text, radix: 16) else {
            return nil
        }
        red = UInt8(truncatingIfNeeded: value >> 16)
        green = UInt8(truncatingIfNeeded: value >> 8)
        blue = UInt8(truncatingIfNeeded: value)
    }

    /// `#RRGGBB`, uppercase.
    public var hex: String {
        String(format: "#%02X%02X%02X", Int(red), Int(green), Int(blue))
    }
}

/// How the colour appears. There is deliberately no strobe or blink: at most a slow fade,
/// far below 3 changes per second (photosensitive epilepsy).
public enum DropEffect: UInt8, Sendable, CaseIterable {
    /// The colour comes on at `fireAt` and stays until the end.
    case solid = 0
    /// The colour fades in and out slowly (the host app chooses the curve, at least 1.5 s).
    case slowFade = 1
}

/// Who signed a drop.
public enum DropSigner: Sendable, Equatable {
    /// The organizer's own key.
    case organizer
    /// A DJ or artist holding a pass from the organizer; the name is the one on the pass.
    case artist(name: String)
}

/// One verified drop.
public struct Drop: Sendable, Equatable, Identifiable {
    /// Random, chosen by the sending phone.
    public let id: UInt64
    /// When the sending phone signed it (its own clock, millisecond precision).
    public let sentAt: Date
    /// When to light up, by the sending phone's clock (millisecond precision).
    public let fireAt: Date
    /// How long the light stays on, 1...30 s.
    public let duration: TimeInterval
    public let color: DropColor
    public let effect: DropEffect
    /// Optional short text to show with the colour; empty means none. At most 40 UTF-8 bytes.
    public let message: String
    public let signer: DropSigner

    public init(
        id: UInt64,
        sentAt: Date,
        fireAt: Date,
        duration: TimeInterval,
        color: DropColor,
        effect: DropEffect,
        message: String,
        signer: DropSigner
    ) {
        self.id = id
        self.sentAt = sentAt
        self.fireAt = fireAt
        self.duration = duration
        self.color = color
        self.effect = effect
        self.message = message
        self.signer = signer
    }

    /// `fireAt + duration`.
    public var endsAt: Date { fireAt.addingTimeInterval(duration) }
}

/// What this phone may do with drops, apart from organizer mode (which the host app reads in
/// `FriendFinderStatus.isOrganizer`).
public struct DropAccess: Sendable, Equatable {
    /// The artist name on the pass this phone holds; nil when it holds none.
    public var artistName: String?
    /// When the pass held stops being valid; nil when none is held.
    public var passValidUntil: Date?

    public init(artistName: String? = nil, passValidUntil: Date? = nil) {
        self.artistName = artistName
        self.passValidUntil = passValidUntil
    }

    /// Whether the pass held is still valid at `date`.
    public func hasValidPass(at date: Date) -> Bool {
        guard let passValidUntil else { return false }
        return date < passValidUntil
    }
}

/// The clock correction between phones (a simplified NTP over Bluetooth, WIRE_FORMAT §19).
/// Drops are timed on "mesh time", this phone's clock plus `offset`; the SDK already converts
/// every time it hands out or takes, so the host app only shows this for diagnostics.
public struct DropClockSync: Sendable, Equatable {
    /// Mesh time minus this phone's clock, in seconds; at most ±2 s.
    public var offset: TimeInterval
    /// Neighbours that answered in the last round; 0 means no correction from them yet.
    public var neighbours: Int
    /// When a round last had answers (this phone's clock); nil before the first.
    public var updatedAt: Date?

    public init(offset: TimeInterval = 0, neighbours: Int = 0, updatedAt: Date? = nil) {
        self.offset = offset
        self.neighbours = neighbours
        self.updatedAt = updatedAt
    }
}

/// Why a drop or a pass could not be made.
public enum DropError: Error, Sendable, Equatable {
    /// This phone is neither the unlocked organizer nor the holder of a valid DJ pass.
    case notAllowed
    /// Organizer only: the build has no organizer public key.
    case noOrganizerKey
    /// `fireAt` is less than `DropRules.minimumLead` or more than `DropRules.maximumLead` ahead.
    case invalidTime
    /// The duration is outside `DropRules.durationRange`.
    case invalidDuration
    /// The message is longer than 40 UTF-8 bytes once cleaned up.
    case messageTooLong
    /// Another drop held by this phone is less than `DropRules.minimumGap` away.
    case tooClose
    /// The pass validity is outside `DropRules.passValidityRange`, or the name is too long.
    case invalidPass
}

/// The limits every phone applies to drops.
public enum DropRules {
    /// A drop heard more than this after its `fireAt` is skipped: no stray lights after the moment.
    public static let lateGrace: TimeInterval = 1
    /// The earliest a drop may be sent for, so it has time to cross the mesh.
    public static let minimumLead: TimeInterval = 2
    /// The latest a drop may be scheduled ahead (scheduled drops included).
    public static let maximumLead: TimeInterval = 3600
    /// How long the light may stay on.
    public static let durationRange: ClosedRange<TimeInterval> = 1...30
    /// Two drops on one phone are at least this far apart (end of one to start of the next),
    /// so no sequence of drops can make the screen flash.
    public static let minimumGap: TimeInterval = 3
    /// The most the light can change per second whatever drops are accepted: a change is the
    /// start or the end of a drop, at least `minimumDuration` or `minimumGap` apart. Far below
    /// 3 per second (photosensitive epilepsy); a test keeps it so.
    public static var maximumChangesPerSecond: Double {
        1 / min(durationRange.lowerBound, minimumGap)
    }
    /// Most bytes of the optional message.
    public static let maxMessageBytes = 40
    /// Most bytes of the artist name on a pass.
    public static let maxArtistNameBytes = 24
    /// How long a DJ pass may be valid: 10 minutes to 6 hours. The code of a pass holds a private
    /// key and cannot be revoked, so the shorter the life the smaller the leak (DECISIONS 78).
    public static let passValidityRange: ClosedRange<TimeInterval> = 600...(6 * 3600)
    /// What the app offers first: one set, 2 hours.
    public static let defaultPassValidity: TimeInterval = 2 * 3600
    /// Phones run clock rounds only while a drop is held that has not ended, or this long after
    /// the last organizer activity (a drop or a pass that verified, a DJ code entered, a pass
    /// made). Outside that a phone sends no clock request and keeps no timer (DECISIONS 77).
    public static let clockSyncWindow: TimeInterval = 600
}

/// Drop Sync, offered by the real engine (`FriendFinderFactory.make`). The host app reaches it
/// with `finder as? DropSyncing`, so `FriendFinder` itself is unchanged.
///
/// Every method may be called from any thread; none blocks on the network.
public protocol DropSyncing: AnyObject, Sendable {
    /// The verified drops that have not ended yet, soonest first. A new stream on each access;
    /// it yields the current list first, then each change. A drop leaves the list when it ends.
    /// Drops sent by this phone are in it too, so the sender lights up with everyone else.
    var upcomingDrops: AsyncStream<[Drop]> { get }

    /// This phone's DJ pass. A new stream on each access; current value first.
    var dropAccess: AsyncStream<DropAccess> { get }

    /// The clock correction between phones. A new stream on each access; current value first.
    /// Every time in `upcomingDrops` and `sendDrop` is already in this phone's own clock.
    var dropClock: AsyncStream<DropClockSync> { get }

    /// Signs and sends a drop to every phone over Bluetooth, at once and twice more within
    /// 1.5 s, and to each neighbour met later until `fireAt`.
    ///
    /// Signed with the organizer key when organizer mode is unlocked, otherwise with the DJ pass
    /// held. The message is cleaned of control characters and trimmed.
    /// - Throws: `DropError`.
    @discardableResult
    func sendDrop(
        fireAt: Date,
        duration: TimeInterval,
        color: DropColor,
        effect: DropEffect,
        message: String
    ) throws -> Drop

    /// Organizer only: makes a DJ pass for `artistName`, valid from now for `validFor` seconds.
    /// Returns the DJ code (text starting with `ffdj1:`) to give to the DJ, for example as a QR
    /// code. The code holds a private key: whoever has it can send drops until it expires.
    /// - Throws: `DropError.notAllowed` unless organizer mode is unlocked, `.noOrganizerKey`,
    ///   `.invalidPass`.
    func makeDropPass(artistName: String, validFor: TimeInterval) throws -> String

    /// Stores a DJ code on this phone (in the Keychain). Returns false when the code does not
    /// parse, its pass does not verify against the configured organizer key, or it has expired.
    func unlockDrops(code: String) -> Bool

    /// Forgets the DJ code held on this phone.
    func lockDrops()

    /// Whether this phone takes part in Drop Sync (the person's switch). Off: it sends no clock
    /// requests and answers none; it still passes frames on like any phone of the mesh. On by
    /// default. The host app also decides what is shown; this only stops the clock traffic.
    func setDropParticipation(_ takesPart: Bool)
}
