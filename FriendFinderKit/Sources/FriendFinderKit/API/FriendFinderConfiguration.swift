import Foundation

/// Tunable intervals and thresholds.
public struct FriendFinderConfiguration: Sendable, Equatable {
    /// Seconds between position sends over Bluetooth. Default 3.
    public var bluetoothSendInterval: TimeInterval
    /// Seconds between position publishes to the internet. Default 7.
    ///
    /// A publish rides on the first Bluetooth send at least this long after the last one, so
    /// with the default 3 s Bluetooth interval publishes are 9 s apart and never 10 s or more.
    /// With fetches every 5 s, a friend on the internet sees the position refreshed at least
    /// every 10 s, moving or not, which leaves about 5 s of the required 15 s for the network
    /// (docs/DECISIONS.md 54).
    public var internetSendInterval: TimeInterval
    /// Movement in meters that triggers an early internet publish. Default 20.
    public var internetMoveThresholdMeters: Double
    /// Seconds between internet fetches. Default 5.
    public var internetFetchInterval: TimeInterval
    /// A profile packet is sent with every Nth position. Default 20.
    public var profileEveryNthPosition: Int
    /// Age limits for `Freshness`. Default `.standard`.
    public var freshness: FreshnessThresholds
    /// Keychain service name for stored keys. Default "app.findme.FriendFinderKit".
    public var keychainService: String
    /// The organizer's Ed25519 public key, 64 hex characters. Announcements are shown only when
    /// signed by it, and `FriendFinder.unlockOrganizer(code:)` succeeds only for the code it
    /// belongs to. `nil` (the default): announcements are neither shown nor sendable. A value
    /// that is not a valid key counts as `nil` (`FriendFinderStatus.announcementsAvailable`
    /// is false).
    public var organizerPublicKeyHex: String?

    /// Creates the default configuration.
    public init() {
        bluetoothSendInterval = 3
        internetSendInterval = 7
        internetMoveThresholdMeters = 20
        internetFetchInterval = 5
        profileEveryNthPosition = 20
        freshness = .standard
        keychainService = "app.findme.FriendFinderKit"
        organizerPublicKeyHex = nil
    }
}
