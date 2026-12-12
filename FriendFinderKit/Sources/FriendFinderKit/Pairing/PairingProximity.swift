import Foundation

/// A link to one other phone, as the engine knows it. It is the identity of the BLE link (a
/// stable handle the engine makes up for the connection), NOT the unauthenticated sender ID in
/// a frame header: proximity readings and packets must be tied to the same radio link, or a far
/// phone could borrow the readings of a near one.
struct PairingPeer: Hashable, Sendable {
    let rawValue: UInt64
}

/// What the engine measured for one peer. The session decides what "near" means.
enum PairingProximity: Sendable, Equatable {
    /// Nothing usable: no reading, a reading the radio marked unavailable.
    case unknown
    /// Ultra-wideband distance from Nearby Interaction, in metres.
    case uwb(distanceMeters: Double)
    /// Bluetooth signal strength of the link, in dBm (negative; closer is larger).
    case rssi(dBm: Int)
    /// The peer is not seen any more, or is known to be far.
    case far
}

/// Timing and thresholds of `PairingSession`.
struct PairingConfig: Sendable, Equatable {
    /// The whole mode, from `start` to a result. The mode is foreground-only and closes after this.
    var sessionTimeout: TimeInterval = 60
    /// Beacons, reveals, confirms and invites are sent again this often until the next step arrives.
    var resendInterval: TimeInterval = 1
    /// Near, by UWB: at most this far.
    var nearDistanceMeters = 0.3
    /// Near, by signal strength: at least this strong...
    var nearRSSI = -45
    /// ...and so for this long without a weaker reading.
    var rssiSustain: TimeInterval = 1
    /// A candidate must be the only phone near, continuously, for this long before this phone
    /// answers it. A second phone that comes close inside this window ends the pairing as
    /// `severalNearby` instead of being quietly left out.
    var lockSettle: TimeInterval = 0.5
    /// A reading older than this counts for nothing.
    var readingFreshness: TimeInterval = 3
    /// A hello not repeated for this long no longer makes its sender a candidate.
    var candidateLifetime: TimeInterval = 5
    /// After this long near-less (before the person confirmed), the pairing ends as `movedAway`.
    var awayGrace: TimeInterval = 3
    /// After locking on a candidate, its reveal must come within this long, else this phone
    /// starts over with a fresh key.
    var revealWait: TimeInterval = 6
    /// After a withdrawn or silent candidate, its hello is ignored for this long. A candidate
    /// that then reveals itself for this phone's current key is not ignored.
    var ignoreWithdrawn: TimeInterval = 10
    /// How many times a mode may start over with a fresh key after this phone had already
    /// revealed its key to a candidate (the candidate withdrew before the code, or stayed silent).
    /// Every restart is one more silent guess at the four digits for someone who sits between
    /// the two phones, so the limit is the bound on guesses: `maxRestarts + 1` per mode. Past it
    /// the mode ends as `interrupted`, and the person sees that something is wrong.
    var maxRestarts = 1
    /// After a result, the last packet (cancel or ack) is still repeated this long.
    var farewellDuration: TimeInterval = 3
    /// Most peers remembered at once; the least recently heard is dropped first.
    var maxTrackedPeers = 16

    static let standard = PairingConfig()
}

/// A packet to send and where it goes. The engine wraps `payload` in a mesh frame of type
/// `0x20` with `ttl = 0`.
struct PairingOutgoing: Equatable, Sendable {
    enum Destination: Equatable, Sendable {
        /// Every open link: a beacon.
        case allLinks
        /// Only this link. An engine that cannot address one link may use every link: the
        /// session names the exchange in the packet and ignores what is not for it.
        case peer(PairingPeer)
    }

    var payload: Data
    var destination: Destination
}
