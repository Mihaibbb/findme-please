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
    /// Heard over Bluetooth while the GPS positions say kilometres apart: one of the fixes is
    /// wrong (a phone indoors or without a SIM gets a very rough position), so no distance is
    /// claimed and the friend is drawn close to me.
    var isNearbyByRadio = false
    /// Where the disc is drawn when the GPS position cannot be trusted or ultra-wideband knows better.
    var shownCoordinate: Coordinate?

    var id: FriendID { friend.id }
    var name: String { friend.name.isEmpty ? Strings.unnamedFriend : friend.name }
    /// A paused friend's last position is not shown anywhere: it would be stale.
    var mapCoordinate: Coordinate? { friend.isPaused ? nil : (shownCoordinate ?? friend.coordinate) }

    /// "A", "AM" for "Ana Maria": what fits in a marker.
    var initials: String {
        let words = name.split(whereSeparator: \.isWhitespace).prefix(2)
        return words.compactMap { $0.first.map(String.init) }.joined().uppercased()
    }

    /// The friend's colour on the map, stable for the life of the group. The palette is shared
    /// with the Live Activity (`Shared/FriendSearchPalette.swift`), which draws the same colour.
    var color: Color { FriendSearchPalette.color(at: colorIndex) }

    /// Which palette entry is the friend's.
    var colorIndex: Int { Int(friend.id.rawValue % UInt64(FriendSearchPalette.colors.count)) }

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
        if isNearbyByRadio { return Strings.nearbyByRadio }
        return distance.map { isPrecise ? Strings.preciseDistance(meters: $0) : Strings.distance(meters: $0) }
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
                var shown: Coordinate?
                if let mine = me.coordinate {
                    if let target = friend.coordinate {
                        let polar = RadarGeometry.polar(from: mine, to: target)
                        // A GPS direction is worth keeping only when the GPS distance is believable.
                        if polar.distance <= implausibleMeters { bearing = polar.bearing }
                    }
                    // Draw the disc at the measured distance from me, not where a rough GPS fix says.
                    shown = destination(from: mine, bearing: bearing ?? 45, meters: max(precise.meters, 1))
                }
                return FriendPlace(friend: friend, distance: precise.meters, bearing: bearing, isPrecise: true, shownCoordinate: shown)
            }
            guard !friend.isPaused, let target = friend.coordinate, let mine = me.coordinate else {
                return FriendPlace(friend: friend, distance: nil, bearing: nil)
            }
            let polar = RadarGeometry.polar(from: mine, to: target)
            if friend.source == .bluetooth, polar.distance > implausibleMeters {
                // Bluetooth reaches tens of metres, a few hundred through other phones: a
                // position kilometres away is a bad fix on one side, not a friend in another town.
                return FriendPlace(
                    friend: friend, distance: nil, bearing: nil, isNearbyByRadio: true,
                    shownCoordinate: destination(from: mine, bearing: 45, meters: 15)
                )
            }
            return FriendPlace(friend: friend, distance: polar.distance, bearing: polar.bearing)
        }
        return places.sorted { a, b in
            let rankA = rank(a), rankB = rank(b)
            if rankA != rankB { return rankA < rankB }
            if let da = a.distance, let db = b.distance, da != db { return da < db }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
    }

    /// Farther than Bluetooth can carry even through seven other phones.
    static let implausibleMeters = 1000.0

    /// The point `meters` from `origin` in direction `bearing` (degrees clockwise from north).
    /// Flat-earth arithmetic: exact enough for the tens of metres it is used for.
    static func destination(from origin: Coordinate, bearing: Double, meters: Double) -> Coordinate {
        let radians = bearing * .pi / 180
        let north = meters * cos(radians), east = meters * sin(radians)
        let latitude = origin.latitude + north / 111_320
        let longitude = origin.longitude + east / (111_320 * max(0.01, cos(origin.latitude * .pi / 180)))
        return Coordinate(latitude: latitude, longitude: longitude)
    }

    private static func rank(_ place: FriendPlace) -> Int {
        if place.isNearbyByRadio { return 0 }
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
    /// In place of a distance, for a friend heard over Bluetooth whose GPS position is not believable.
    static let nearbyByRadio = "aproape, prin Bluetooth"
    static var cardSourcePrecise: String { "\(sourceLabel) \(sourcePrecise)" }

    /// "0,4 m", "3,2 m" under ten metres; whole metres above. For ultra-wideband distances.
    static func preciseDistance(meters: Double) -> String {
        guard meters < 10 else { return distance(meters: meters) }
        let value = (max(0, meters) * 10).rounded() / 10
        return value.formatted(.number.precision(.fractionLength(1)).locale(Locale(identifier: "ro_RO"))) + " m"
    }
}
