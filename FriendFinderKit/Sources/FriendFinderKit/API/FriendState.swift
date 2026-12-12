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
    /// What the Bluetooth signal says about the distance, while the friend is heard directly
    /// (a frame of theirs arrived with zero hops on a link whose signal this phone reads, in the
    /// last 30 s); `nil` otherwise. Rough and without direction (see `FriendProximity`).
    public let proximity: FriendProximity?
    /// Whether a frame of this friend arrived with zero hops in the last 30 s, so the friend is
    /// in Bluetooth range of this phone itself and not only reached through other phones.
    /// `proximity` can still be `nil` then: this phone reads the signal of a link only where it
    /// is the Bluetooth central.
    public let isHeardDirectly: Bool

    /// Creates a friend state.
    public init(
        id: FriendID,
        name: String,
        coordinate: Coordinate?,
        updatedAt: Date?,
        source: Source,
        battery: UInt8?,
        accuracyMeters: Double?,
        isPaused: Bool,
        proximity: FriendProximity? = nil,
        isHeardDirectly: Bool = false
    ) {
        self.id = id
        self.name = name
        self.coordinate = coordinate
        self.updatedAt = updatedAt
        self.source = source
        self.battery = battery
        self.accuracyMeters = accuracyMeters
        self.isPaused = isPaused
        self.proximity = proximity
        self.isHeardDirectly = isHeardDirectly
    }

    /// The same state with the proximity data replaced.
    func with(proximity: FriendProximity?, isHeardDirectly: Bool) -> FriendState {
        FriendState(
            id: id,
            name: name,
            coordinate: coordinate,
            updatedAt: updatedAt,
            source: source,
            battery: battery,
            accuracyMeters: accuracyMeters,
            isPaused: isPaused,
            proximity: proximity,
            isHeardDirectly: isHeardDirectly
        )
    }

    /// How fresh the position is at `now`; `nil` when `updatedAt` is `nil`.
    public func freshness(at now: Date, thresholds: FreshnessThresholds = .standard) -> Freshness? {
        guard let updatedAt else { return nil }
        return thresholds.freshness(ofAge: now.timeIntervalSince(updatedAt))
    }
}
