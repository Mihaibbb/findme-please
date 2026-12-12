import Foundation

/// A position this phone takes from a friend it hears right next to it, while its own fix is
/// poor or missing (indoors, no SIM: iOS can report a place tens of kilometers away).
struct BorrowedPosition: Sendable, Equatable {
    let donor: FriendID
    let coordinate: Coordinate
    /// The accuracy to show and to send, in meters, as the wire carries it (whole, at most 254).
    let accuracyMeters: Double
    /// When the donor's fix was taken (the donor's clock, never later than now).
    let fixTime: Date
}

/// When a phone borrows a position, and from whom (docs/DECISIONS.md, entry 66).
///
/// The rules, all of them required:
/// - the own fix is poor: none in the last 30 s, or a horizontal accuracy worse than 100 m;
/// - the donor's fix is good: accuracy known and at most 30 m, taken at most 30 s ago;
/// - the donor is heard directly in the band "very close" or closer;
/// - no chains: a borrowed position goes out with an accuracy of at least 31 m, more than a
///   donor may have, so nobody can borrow from a borrower (the wire has no spare flag for
///   "borrowed", and WIRE_FORMAT section 5 is frozen).
///
/// Two good fixes that merely disagree never trigger it: the own fix is not poor.
enum BorrowRule {
    static let ownFixMaxAge: TimeInterval = 30
    static let ownFixPoorAccuracy = 100.0
    static let donorMaxAccuracy = 30.0
    static let donorMaxAge: TimeInterval = 30
    /// A donor's clock may be this far ahead of this phone's.
    static let donorClockTolerance: TimeInterval = 10
    static let farthestBand = ProximityBand.veryClose
    /// Just above `donorMaxAccuracy`: what makes a borrowed position unfit to lend.
    static let minimumAccuracy = donorMaxAccuracy + 1

    struct Candidate: Sendable, Equatable {
        let id: FriendID
        let fix: PositionPacket.Fix
        let proximity: FriendProximity
    }

    /// Whether the own fix is too poor to rely on at `now`.
    static func ownFixIsPoor(_ fix: LocationFix?, now: Date) -> Bool {
        guard let fix else { return true }
        let age = now.timeIntervalSince(fix.timestamp)
        return age > ownFixMaxAge || fix.accuracyMeters > ownFixPoorAccuracy || !fix.accuracyMeters.isFinite
    }

    /// The position to borrow, or nil. The donor in use (`current`) is kept while it still
    /// qualifies, so two friends standing together do not take turns; otherwise the closest
    /// band, then the best accuracy, then the lowest ID.
    static func choose(candidates: [Candidate], current: FriendID?, now: Date) -> BorrowedPosition? {
        let eligible = candidates.filter { isGoodDonor($0, now: now) }
        let chosen = eligible.first { $0.id == current }
            ?? eligible.min { lhs, rhs in
                let left = (lhs.proximity.band.rawValue, lhs.fix.accuracyMeters ?? 255, lhs.id.rawValue)
                let right = (rhs.proximity.band.rawValue, rhs.fix.accuracyMeters ?? 255, rhs.id.rawValue)
                return left < right
            }
        guard let chosen, let donorAccuracy = chosen.fix.accuracyMeters else { return nil }
        let accuracy = min(254, max((Double(donorAccuracy) + chosen.proximity.upperMeters).rounded(.up), minimumAccuracy))
        return BorrowedPosition(
            donor: chosen.id,
            coordinate: chosen.fix.coordinate,
            accuracyMeters: accuracy,
            fixTime: min(chosen.fix.time, now)
        )
    }

    private static func isGoodDonor(_ candidate: Candidate, now: Date) -> Bool {
        guard let accuracy = candidate.fix.accuracyMeters, Double(accuracy) <= donorMaxAccuracy else { return false }
        let age = now.timeIntervalSince(candidate.fix.time)
        guard age <= donorMaxAge, age >= -donorClockTolerance else { return false }
        return candidate.proximity.band <= farthestBand
    }
}
