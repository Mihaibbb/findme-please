import Foundation

/// Tunable intervals and thresholds.
public struct FriendFinderConfiguration: Sendable, Equatable {
    /// Seconds between position rounds. Default 3.
    ///
    /// Every round builds a position and decides the internet publish; the position goes
    /// over Bluetooth too unless the phone stands still (`bluetoothStillSendInterval`).
    /// While moving, Bluetooth gets a position every round.
    public var bluetoothSendInterval: TimeInterval
    /// Seconds between positions over Bluetooth while the phone stands still. Default 6.
    ///
    /// A round skips the Bluetooth send when all of these hold: the last position sent over
    /// Bluetooth is less than this old (less 10 % for timer drift), the state (fix, no fix,
    /// paused) is the same, the fix has not moved `bluetoothMoveThresholdMeters` for this
    /// interval's worth of time, and the round's position is not published to the internet
    /// (a published position always goes over Bluetooth too, so neighbours drop the internet
    /// copy as a duplicate). With the defaults a still phone sends every second round, 6 s
    /// instead of 3 s, or 2 rounds in 3 while it publishes to the internet every 9 s. A
    /// pause, a resume, a group change and the catch-up for a new neighbour always go out at
    /// once. At least `bluetoothSendInterval`, which turns the skipping off
    /// (docs/DECISIONS.md 57).
    public var bluetoothStillSendInterval: TimeInterval
    /// Movement, in meters per `bluetoothStillSendInterval`, that counts as moving and keeps
    /// Bluetooth on every round. Default 5.
    ///
    /// It is measured from the fix last sent over Bluetooth and scaled by the time since:
    /// with the defaults, 2.5 m after 3 s, that is a pace of about 0.8 m/s or faster. At least
    /// 0; 0 turns the skipping off.
    public var bluetoothMoveThresholdMeters: Double
    /// Seconds between position publishes to the internet. Default 7.
    ///
    /// A publish rides on the first position round at least this long after the last one,
    /// whether that round also sends over Bluetooth or not, so with the default 3 s round
    /// interval publishes are 9 s apart and never 10 s or more.
    /// With fetches every 5 s, a friend on the internet sees the position refreshed at least
    /// every 10 s, moving or not, which leaves about 5 s of the required 15 s for the network
    /// (docs/DECISIONS.md 54).
    public var internetSendInterval: TimeInterval
    /// Movement in meters that triggers an early internet publish. Default 20.
    public var internetMoveThresholdMeters: Double
    /// Seconds between internet fetches. Default 5.
    public var internetFetchInterval: TimeInterval
    /// A profile packet is sent with every Nth position round (every 60 s with the
    /// defaults), over Bluetooth and to the internet, whether the round's position went over
    /// Bluetooth or not. Default 20.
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
        bluetoothStillSendInterval = 6
        bluetoothMoveThresholdMeters = 5
        internetSendInterval = 7
        internetMoveThresholdMeters = 20
        internetFetchInterval = 5
        profileEveryNthPosition = 20
        freshness = .standard
        keychainService = "app.findme.FriendFinderKit"
        organizerPublicKeyHex = nil
    }
}
