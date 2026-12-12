import Foundation

/// Tunable intervals and thresholds.
public struct FriendFinderConfiguration: Sendable, Equatable {
    /// Seconds between position sends over Bluetooth. Default 3.
    public var bluetoothSendInterval: TimeInterval
    /// Seconds between position publishes to the internet. Default 20.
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
        internetSendInterval = 20
        internetMoveThresholdMeters = 20
        internetFetchInterval = 5
        profileEveryNthPosition = 20
        freshness = .standard
        keychainService = "app.findme.FriendFinderKit"
        organizerPublicKeyHex = nil
    }
}
