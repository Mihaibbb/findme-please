import Foundation

/// How recent a friend's position is.
public enum Freshness: Sendable, Equatable {
    /// Younger than `FreshnessThresholds.liveMaxAge`.
    case live
    /// Not live, but no older than `FreshnessThresholds.recentMaxAge`.
    case recent
    /// Older than `FreshnessThresholds.recentMaxAge`.
    case old
}

/// The one place where the age limits for `Freshness` are configured.
public struct FreshnessThresholds: Sendable, Equatable {
    /// Ages below this are `.live`, in seconds. Default 60.
    public var liveMaxAge: TimeInterval
    /// Ages up to and including this are at most `.recent`, in seconds. Default 600.
    public var recentMaxAge: TimeInterval

    /// Creates thresholds; defaults are 60 and 600 seconds.
    public init(liveMaxAge: TimeInterval = 60, recentMaxAge: TimeInterval = 600) {
        self.liveMaxAge = liveMaxAge
        self.recentMaxAge = recentMaxAge
    }

    /// The default thresholds (60 s and 600 s).
    public static let standard = FreshnessThresholds()

    /// Classifies an age in seconds.
    ///
    /// `age < liveMaxAge` is `.live`; `liveMaxAge ≤ age ≤ recentMaxAge` is `.recent`;
    /// `age > recentMaxAge` is `.old`. A negative age (clock skew) is `.live`.
    public func freshness(ofAge age: TimeInterval) -> Freshness {
        if age < liveMaxAge { return .live }
        if age <= recentMaxAge { return .recent }
        return .old
    }
}
