import Foundation

/// Every number `InternetCourier` uses. `standard` takes the public values from
/// `FriendFinderConfiguration`; the rest are internal limits.
struct InternetCourierConfig: Sendable, Equatable {
    // MARK: Fetching

    /// Seconds between fetches while started and in a group.
    var fetchInterval: TimeInterval = 5
    /// How far back the first fetch after start or a group change looks, and the oldest
    /// `since` ever asked for. Matches the relay's 10-minute retention.
    var fetchLookback: TimeInterval = 600
    /// Later fetches ask from the newest `sentAt` seen minus this overlap.
    var fetchOverlap: TimeInterval = 5
    /// A fetched frame older than this is dropped (WIRE_FORMAT §6 rule 7).
    var maxPacketAge: TimeInterval = 600
    /// A fetched frame whose `sentAt` is further ahead than this does not move `since`
    /// (WIRE_FORMAT §6 rule 5 skew).
    var maxFutureSkew: TimeInterval = 120
    /// At most this many packets of one fetch response are looked at; the rest are dropped.
    var maxPacketsPerFetch = 1000

    // MARK: Dedup

    /// Entries in the dedup cache shared by fetched, published and bridged frames.
    var dedupCapacity = 4096
    /// Seconds a dedup entry lives.
    var dedupTTL: TimeInterval = 600

    // MARK: Reachability

    /// Consecutive failed calls after which the internet counts as unreachable.
    var unreachableAfterFailures = 3
    /// Seconds without any success, while a call was pending, after which it counts as unreachable.
    var unreachableAfterSilence: TimeInterval = 60
    /// While unreachable, one upload attempt is allowed per this many seconds.
    var unreachableRetryInterval: TimeInterval = 10
    /// A transport call not answered within this many seconds counts as failed.
    var requestTimeout: TimeInterval = 15
    /// A cancelled call keeps its slot until it returns, or for at most this many seconds.
    var drainTimeout: TimeInterval = 60

    // MARK: Uploads

    /// Own publishes in flight at once; further ones are dropped.
    var maxOwnPublishesInFlight = 4
    /// Bridge uploads in flight at once; further ones are dropped.
    var maxBridgeUploadsInFlight = 20

    // MARK: Bridge

    /// At most one position frame per originating sender is bridged per this many seconds.
    var bridgePositionMinInterval: TimeInterval = 10
    /// Bridge uploads per second, all groups together.
    var bridgeRatePerSecond: Double = 5
    var bridgeBurst: Double = 20
    /// Bridge uploads per second for one group tag.
    var bridgeRatePerGroupPerSecond: Double = 2
    var bridgeBurstPerGroup: Double = 6
    /// Bounded tables of the bridge rules.
    var maxBridgeGroupsTracked = 256
    var maxBridgeSendersTracked = 1024

    init() {}

    /// The defaults, with the public values taken from `configuration`.
    init(_ configuration: FriendFinderConfiguration) {
        fetchInterval = configuration.internetFetchInterval
    }

    static let standard = InternetCourierConfig(FriendFinderConfiguration())
}
