import Foundation

/// A rough walking time from the straight-line distance, for the cards of a friend and of a place.
///
/// It is an estimate and says so: the line is not a street (a detour factor stands in for the
/// streets), and nobody walks at exactly 1.3 m/s. Nothing is asked from any server, so no
/// position leaves the phone for it.
enum WalkingTime {
    /// A relaxed walking pace, in metres per second.
    static let speed = 1.3
    /// Streets are longer than the straight line.
    static let detourFactor = 1.3
    /// Nearer than this the distance says it all, and the GPS error is bigger than the walk.
    static let minimumMeters = 100.0
    /// From this many minutes on, a walk is no longer a thing to put a number on.
    static let maximumMinutes = 60

    /// Whole minutes, rounded up, or `nil` when the walk is too short or too long to be worth saying.
    static func minutes(forMeters meters: Double) -> Int? {
        guard meters.isFinite, meters >= minimumMeters else { return nil }
        let minutes = Int((meters * detourFactor / speed / 60).rounded(.up))
        return minutes < maximumMinutes ? minutes : nil
    }
}

extension FriendPlace {
    /// "cam 4 min pe jos", or `nil` where it is not worth saying.
    var walkingText: String? {
        distance.flatMap(WalkingTime.minutes(forMeters:)).map(Strings.walkingEstimate(minutes:))
    }
}

extension PlaceSpot {
    /// "cam 4 min pe jos", or `nil` where it is not worth saying.
    var walkingText: String? {
        distance.flatMap(WalkingTime.minutes(forMeters:)).map(Strings.walkingEstimate(minutes:))
    }
}
