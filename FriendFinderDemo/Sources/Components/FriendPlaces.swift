import FriendFinderKit
import SwiftUI

/// One friend as the map, the radar and the panel see it: where they are relative to me, if known.
struct FriendPlace: Identifiable, Equatable {
    let friend: FriendState
    /// Metres from me; `nil` when either position is unknown or the friend paused.
    let distance: Double?
    /// Degrees clockwise from north, from me to the friend; `nil` like `distance`.
    let bearing: Double?
    /// `distance` comes from ultra-wideband ranging, not from the two GPS positions.
    var isPrecise = false

    var id: FriendID { friend.id }
    var name: String { friend.name.isEmpty ? Strings.unnamedFriend : friend.name }
    /// A paused friend's last position is not shown anywhere: it would be stale.
    var mapCoordinate: Coordinate? { friend.isPaused ? nil : friend.coordinate }

    /// "A", "AM" for "Ana Maria": what fits in a marker.
    var initials: String {
        let words = name.split(whereSeparator: \.isWhitespace).prefix(2)
        return words.compactMap { $0.first.map(String.init) }.joined().uppercased()
    }

    /// The friend's colour on the map, stable for the life of the group. Never blue (that is me),
    /// never grey (an old position), and none of the crowd layer's yellow, orange and plum.
    var color: Color {
        let palette: [Color] = [.purple, .pink, .indigo, .brown, .cyan, .teal, .mint]
        return palette[Int(friend.id.rawValue % UInt64(palette.count))]
    }

    /// The position is old or missing: the marker is grey, and so is everything drawn for it.
    func isOld(at now: Date) -> Bool {
        let freshness = friend.freshness(at: now)
        return freshness == .old || freshness == nil
    }

    /// The colour of the line and highlights for this friend now: grey for an old position.
    func currentColor(at now: Date) -> Color {
        isOld(at: now) ? .gray : color
    }

    /// Distance in words, if known.
    var distanceText: String? {
        distance.map { isPrecise ? Strings.preciseDistance(meters: $0) : Strings.distance(meters: $0) }
    }

    /// Where the friend is, in words: relative to the way the phone points when it gives a heading,
    /// otherwise relative to north.
    func directionText(heading: Double?) -> String? {
        bearing.map { Strings.direction(bearing: $0, heading: heading) }
    }

    /// The VoiceOver label of a marker or a chip.
    func accessibilityLabel(heading: Double?, now: Date) -> String {
        if friend.isPaused { return Strings.friendLabel(name: name, distance: Strings.paused, direction: nil, freshness: nil) }
        guard friend.coordinate != nil else {
            return Strings.friendLabel(name: name, distance: Strings.noPosition, direction: nil, freshness: nil)
        }
        let freshness = friend.freshness(at: now).map { FreshnessDot.label(for: $0) }
        return Strings.friendLabel(name: name, distance: distanceText, direction: directionText(heading: heading), freshness: freshness)
    }
}

enum FriendPlaces {
    /// Every friend, nearest first, then those with a position but no distance (mine is unknown),
    /// then those with no position. Ties keep the name order, so the list does not shuffle.
    static func make(friends: [FriendState], me: SelfState, precise: MapPrecise? = nil, now: Date = Date()) -> [FriendPlace] {
        let places = friends.map { friend -> FriendPlace in
            // Ultra-wideband knows the distance far better than two GPS fixes a few metres apart.
            if let precise, precise.friend == friend.id, !friend.isPaused, now.timeIntervalSince(precise.at) <= 5 {
                var bearing: Double?
                if let target = friend.coordinate, let mine = me.coordinate {
                    bearing = RadarGeometry.polar(from: mine, to: target).bearing
                }
                return FriendPlace(friend: friend, distance: precise.meters, bearing: bearing, isPrecise: true)
            }
            guard !friend.isPaused, let target = friend.coordinate, let mine = me.coordinate else {
                return FriendPlace(friend: friend, distance: nil, bearing: nil)
            }
            let polar = RadarGeometry.polar(from: mine, to: target)
            return FriendPlace(friend: friend, distance: polar.distance, bearing: polar.bearing)
        }
        return places.sorted { a, b in
            let rankA = rank(a), rankB = rank(b)
            if rankA != rankB { return rankA < rankB }
            if let da = a.distance, let db = b.distance, da != db { return da < db }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
    }

    private static func rank(_ place: FriendPlace) -> Int {
        if place.distance != nil { return 0 }
        if place.mapCoordinate != nil { return 1 }
        return 2
    }
}

/// Re-renders `content` exactly when a position's freshness changes (at 60 s and 600 s of age),
/// so markers fade without a clock ticking every second.
struct FreshnessTimeline<Content: View>: View {
    let updatedAt: Date?
    @ViewBuilder let content: (Date) -> Content

    var body: some View {
        TimelineView(.explicit(Self.changes(of: updatedAt))) { _ in
            content(Date())
        }
    }

    private static func changes(of updatedAt: Date?) -> [Date] {
        guard let updatedAt else { return [] }
        let limits = FreshnessThresholds.standard
        // A little after each limit, so the new value is already the one computed.
        return [limits.liveMaxAge, limits.recentMaxAge].map { updatedAt.addingTimeInterval($0 + 0.05) }
    }
}

/// The ultra-wideband distance to one friend, rounded for the map so it does not redraw on
/// every measurement.
struct MapPrecise: Equatable {
    let friend: FriendID
    let meters: Double
    let at: Date

    static func == (a: MapPrecise, b: MapPrecise) -> Bool { a.friend == b.friend && a.meters == b.meters }
}

extension Strings {
    /// After "Primită prin": the distance on screen comes from ultra-wideband ranging.
    static let sourcePrecise = "căutare precisă (UWB)"
    static var cardSourcePrecise: String { "\(sourceLabel) \(sourcePrecise)" }

    /// "0,4 m", "3,2 m" under ten metres; whole metres above. For ultra-wideband distances.
    static func preciseDistance(meters: Double) -> String {
        guard meters < 10 else { return distance(meters: meters) }
        let value = (max(0, meters) * 10).rounded() / 10
        return value.formatted(.number.precision(.fractionLength(1)).locale(Locale(identifier: "ro_RO"))) + " m"
    }
}
