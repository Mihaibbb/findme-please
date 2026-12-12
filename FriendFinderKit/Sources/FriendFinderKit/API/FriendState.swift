import Foundation

/// How the most recent packet from a friend reached this device.
public enum Source: Sendable, Equatable {
    /// Through the internet relay.
    case internet
    /// Relayed by another member that has internet access.
    case bridge
    /// Directly over Bluetooth.
    case bluetooth
}

/// The latest known state of one group member.
public struct FriendState: Sendable, Equatable, Identifiable {
    /// The member's identifier.
    public let id: FriendID
    /// Display name; empty until the friend's profile arrives.
    public let name: String
    /// Last known position; `nil` when none was received or sharing is paused.
    public let coordinate: Coordinate?
    /// Time of the GPS fix behind `coordinate`.
    public let updatedAt: Date?
    /// How the most recent packet from this friend arrived.
    public let source: Source
    /// Battery level in percent, 0 to 100.
    public let battery: UInt8?
    /// Horizontal accuracy of the fix, in meters.
    public let accuracyMeters: Double?
    /// Whether the friend paused sharing.
    public let isPaused: Bool

    /// Creates a friend state.
    public init(
        id: FriendID,
        name: String,
        coordinate: Coordinate?,
        updatedAt: Date?,
        source: Source,
        battery: UInt8?,
        accuracyMeters: Double?,
        isPaused: Bool
    ) {
        self.id = id
        self.name = name
        self.coordinate = coordinate
        self.updatedAt = updatedAt
        self.source = source
        self.battery = battery
        self.accuracyMeters = accuracyMeters
        self.isPaused = isPaused
    }

    /// How fresh the position is at `now`; `nil` when `updatedAt` is `nil`.
    public func freshness(at now: Date, thresholds: FreshnessThresholds = .standard) -> Freshness? {
        guard let updatedAt else { return nil }
        return thresholds.freshness(ofAge: now.timeIntervalSince(updatedAt))
    }
}
