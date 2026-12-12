import FriendFinderKit
import SwiftUI

/// What can honestly be said about where a friend is relative to a venue.
///
/// A phone indoors often reports a position 20 m or more off, so a hall is named only when the fix
/// is good, and with "probabil" when it is only fair. With a poor fix the most that is said is
/// that the friend is at the venue, and only when the fix, widened by its own error, touches the
/// building.
enum VenueHere {
    /// Up to this accuracy (metres, smaller is better) a hall is named plainly.
    static let plainAccuracy = 15.0
    /// Up to this accuracy a hall is named with "probabil"; above it, never.
    static let hallAccuracy = 25.0

    enum Place: Equatable {
        /// Inside a hall, with a good fix.
        case zone(VenuePlan.Zone, VenuePlan)
        /// Inside a hall, with a fair fix.
        case probablyZone(VenuePlan.Zone, VenuePlan)
        /// At the venue, no hall to name.
        case venue(VenuePlan)
    }

    /// Where `coordinate` is, given the fix's `accuracy` in metres (`nil` when the phone gave none,
    /// which is treated as a poor fix). `nil` when it is not at any venue.
    static func place(of coordinate: Coordinate, accuracy: Double?, in plans: [VenuePlan] = VenueCatalog.plans) -> Place? {
        for plan in plans {
            let reach = max(0, accuracy ?? 0)
            guard plan.distanceToVenue(from: coordinate) <= reach else { continue }
            if let accuracy, accuracy <= hallAccuracy, let zone = plan.zone(containing: coordinate) {
                return accuracy <= plainAccuracy ? .zone(zone, plan) : .probablyZone(zone, plan)
            }
            return .venue(plan)
        }
        return nil
    }

    /// The one short line for a friend, or `nil` when there is nothing to say: paused, no position,
    /// or a position that is no longer fresh.
    static func line(for friend: FriendState, now: Date = Date(), in plans: [VenuePlan] = VenueCatalog.plans) -> String? {
        guard !friend.isPaused, let coordinate = friend.coordinate, friend.freshness(at: now) != .old else { return nil }
        guard let place = place(of: coordinate, accuracy: friend.accuracyMeters, in: plans) else { return nil }
        switch place {
        case let .zone(zone, _): return Strings.venueInZone(zone.name)
        case let .probablyZone(zone, _): return Strings.venueProbablyInZone(zone.name)
        case let .venue(plan): return Strings.venueAt(plan.displayShortName)
        }
    }
}

/// The friend's place at the venue as one quiet line; nothing at all when there is none.
struct VenueLine: View {
    let friend: FriendState

    var body: some View {
        if let text = VenueHere.line(for: friend) {
            Label(text, systemImage: "building.2")
                .font(.subheadline)
                .foregroundStyle(VenueStyle.text)
                .lineLimit(2)
        }
    }
}
