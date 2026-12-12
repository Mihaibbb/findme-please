import Foundation

/// How close a friend heard directly over Bluetooth is, in coarse steps.
///
/// Bluetooth signal strength gives a rough distance and no direction. The bands are the only
/// honest way to say it: the limits are of the estimated distance (`FriendProximity.estimatedMeters`),
/// which can be off by a factor of two or more (docs/DECISIONS.md, entry 65).
public enum ProximityBand: Int, Sendable, Comparable, CaseIterable {
    /// Estimated 1 m or less.
    case touching = 0
    /// Estimated more than 1 m, at most 3 m.
    case veryClose = 1
    /// Estimated more than 3 m, at most 8 m.
    case close = 2
    /// Estimated more than 8 m, at most 20 m.
    case near = 3
    /// Heard directly, farther than 20 m (or too weak to say more).
    case inRange = 4

    public static func < (lhs: ProximityBand, rhs: ProximityBand) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    /// The estimated distances that fall in this band, in meters (the standard limits of
    /// `ProximityConfig`); the upper end of `inRange` is infinite. The real distance can be off
    /// by a factor of two from the estimate (`FriendProximity.lowerMeters`, `upperMeters`).
    public var rangeMeters: ClosedRange<Double> {
        switch self {
        case .touching: 0 ... 1
        case .veryClose: 1 ... 3
        case .close: 3 ... 8
        case .near: 8 ... 20
        case .inRange: 20 ... .infinity
        }
    }
}

/// What the Bluetooth signal of a link to a friend says about the distance to that friend.
/// Present on `FriendState.proximity` only while the friend is heard directly (the signal of a
/// link that carried a frame of theirs with zero hops in the last 30 s, read in the last 10 s).
public struct FriendProximity: Sendable, Equatable {
    /// The band, with hysteresis: it does not flicker at a limit.
    public let band: ProximityBand
    /// Best estimate of the distance, in meters, from the smoothed signal strength.
    public let estimatedMeters: Double
    /// Lower end of the plausible distance, in meters (about one standard deviation of the
    /// signal strength, 6 dB, below the estimate).
    public let lowerMeters: Double
    /// Upper end of the plausible distance, in meters (about one standard deviation above the
    /// estimate; at most 100 m, the range of Bluetooth LE).
    public let upperMeters: Double
    /// When the newest signal reading behind this was taken.
    public let updatedAt: Date

    /// Creates a value.
    public init(band: ProximityBand, estimatedMeters: Double, lowerMeters: Double, upperMeters: Double, updatedAt: Date) {
        self.band = band
        self.estimatedMeters = estimatedMeters
        self.lowerMeters = lowerMeters
        self.upperMeters = upperMeters
        self.updatedAt = updatedAt
    }

    /// The estimate rounded the way it is published: half meters below 10 m, whole meters
    /// above. The friends stream carries a new value only when this or the band changes.
    public var roundedEstimateMeters: Double {
        estimatedMeters < 10 ? (estimatedMeters * 2).rounded() / 2 : estimatedMeters.rounded()
    }

    /// Whether a distance computed from two GPS positions is worth showing next to this band.
    /// It is not when it contradicts the band (outside the band's range even after allowing for
    /// the GPS uncertainty), and not when the GPS uncertainty is wider than the band itself
    /// (a GPS distance of 8 m with 10 m of uncertainty says less than "touching"). The band
    /// "in range" has no upper limit, so it never makes a consistent distance less useful.
    ///
    /// - Parameters:
    ///   - distance: GPS distance between the two phones, in meters.
    ///   - uncertaintyMeters: the two horizontal accuracies combined, in meters.
    public func gpsDistanceIsUseful(_ distance: Double, uncertaintyMeters: Double) -> Bool {
        let range = band.rangeMeters
        let uncertainty = max(0, uncertaintyMeters)
        guard distance >= range.lowerBound - uncertainty, distance <= range.upperBound + uncertainty else { return false }
        return range.upperBound.isInfinite || uncertainty <= range.upperBound - range.lowerBound
    }
}
