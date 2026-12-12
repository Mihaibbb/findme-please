import Foundation

/// What the courier knows about the internet path.
enum InternetReachability: Sendable, Equatable {
    /// No call has finished since the courier was created.
    case unknown
    /// The last call that finished succeeded, or failed fewer times in a row than the limit.
    case reachable
    /// Too many failures in a row, or no success for too long while a call was pending.
    case unreachable
}

/// What happened to the frames the courier handled. Every counter only grows.
struct InternetCourierCounters: Sendable, Equatable {
    /// Own frames uploaded successfully.
    var published = 0
    /// Frames heard over Bluetooth and uploaded successfully as a bridge.
    var bridged = 0
    /// Fetched frames handed to the packet handler.
    var fetched = 0
    /// Fetched frames already seen, and bridge offers of frames already seen.
    var duplicates = 0
    /// Frames not uploaded (stopped, over a limit, unreachable, no group tag) and fetched
    /// packets discarded (malformed, another group, too old, over the per-fetch limit).
    var dropped = 0
    /// Transport calls that threw or timed out.
    var failures = 0
}

/// A snapshot of the courier. Holds no packet bytes and no group tag.
struct InternetCourierStatus: Sendable, Equatable {
    var reachability: InternetReachability = .unknown
    /// Last successful upload, own or bridged.
    var lastPublishAt: Date?
    /// Last successful fetch, even an empty one.
    var lastFetchAt: Date?
    /// Last frame handed to the packet handler.
    var lastPacketAt: Date?
    /// A short English description of the last failure; never contains payload or tag.
    var lastError: String?
    var counters = InternetCourierCounters()

    var reachable: Bool { reachability == .reachable }
}
