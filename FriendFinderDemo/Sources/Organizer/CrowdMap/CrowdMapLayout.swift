import CoreGraphics
import Foundation

// The organizer's live map draws a crowd from COUNTS. This file holds the ground it draws on:
// plain data in metres (x east, y SOUTH, so it matches the screen), no view and no framework.
//
// PRIVACY: nothing here is a person or a position. A zone has a shape and a relative density;
// the field (CrowdMapField.swift) turns them into counts per 50 m cell. Decision 42 stands.

typealias CrowdPoint = SIMD2<Float>

/// The outline of a crowd area. Its `weight` is how much of a point belongs to the area, 0...1.
enum CrowdShape: Sendable {
    case ellipse(centre: CrowdPoint, radii: CrowdPoint)
    case polygon([CrowdPoint])

    func weight(_ x: Float, _ y: Float) -> Float {
        switch self {
        case let .ellipse(c, r):
            let dx = (x - c.x) / r.x, dy = (y - c.y) / r.y
            let d = (dx * dx + dy * dy).squareRoot()
            if d <= 0.82 { return 1 }
            if d >= 1.12 { return 0 }
            let t = (1.12 - d) / 0.30
            return t * t * (3 - 2 * t)
        case let .polygon(points):
            return CrowdShape.contains(points, x, y) ? 1 : 0
        }
    }

    var bounds: (min: CrowdPoint, max: CrowdPoint) {
        switch self {
        case let .ellipse(c, r): return (c - r, c + r)
        case let .polygon(points):
            var lo = points.first ?? .zero, hi = lo
            for p in points { lo = pointwiseMin(lo, p); hi = pointwiseMax(hi, p) }
            return (lo, hi)
        }
    }

    var centre: CrowdPoint {
        switch self {
        case let .ellipse(c, _): return c
        case let .polygon(points):
            guard !points.isEmpty else { return .zero }
            return points.reduce(CrowdPoint.zero, +) / Float(points.count)
        }
    }

    /// Even-odd point in polygon.
    static func contains(_ polygon: [CrowdPoint], _ x: Float, _ y: Float) -> Bool {
        guard polygon.count >= 3 else { return false }
        var inside = false
        var j = polygon.count - 1
        for i in polygon.indices {
            let a = polygon[i], b = polygon[j]
            if (a.y > y) != (b.y > y), x < (b.x - a.x) * (y - a.y) / (b.y - a.y) + a.x { inside.toggle() }
            j = i
        }
        return inside
    }
}

/// How busy a zone is through the evening: a base level plus bumps around set times.
struct CrowdProfile: Sendable {
    struct Bump: Sendable { let hour: Float; let width: Float; let height: Float }
    let base: Float
    let bumps: [Bump]

    /// The level at `hour` (16.0 ... 26.0, after midnight counted past 24).
    func level(at hour: Float) -> Float {
        var value = base
        for b in bumps {
            let z = (hour - b.hour) / b.width
            value += b.height * exp(-0.5 * z * z)
        }
        return value
    }
}

enum CrowdZoneKind: String, Sendable {
    case stage, food, entrance, beach, hall
}

struct CrowdZone: Identifiable, Sendable {
    let id: String
    let name: String
    let kind: CrowdZoneKind
    let shape: CrowdShape
    /// People per area, relative to the other zones.
    let density: Float
    let profile: CrowdProfile
    /// Where the name is written.
    let label: CrowdPoint
    /// Mean stay in minutes: a DEMO value, shown as "estimare".
    let dwellMinutes: Int
}

/// A stage bar or other solid mark drawn on the ground.
struct CrowdBar: Sendable {
    let rect: CGRect
    let name: String?
}

struct CrowdMarker: Sendable {
    let point: CrowdPoint
    let name: String
    let symbol: String
}

/// A whole venue to draw: ground, zones, marks. Everything in metres.
struct CrowdLayout: Identifiable, Sendable {
    let id: String
    let name: String
    /// The picker's short label.
    let pickerName: String
    /// What the page says about where the layout comes from.
    let provenance: String
    let isDemoLayout: Bool
    /// What the drawing covers.
    let bounds: CGRect
    /// The ground that holds the crowd (a rectangle for a festival, the building for a hall).
    let ground: [CrowdPoint]
    /// The sea, drawn on one side; empty for a hall.
    let sea: [CrowdPoint]
    let beach: [CrowdPoint]
    let zones: [CrowdZone]
    let bars: [CrowdBar]
    let paths: [[CrowdPoint]]
    let markers: [CrowdMarker]
    /// Halls of a building, outlined (empty for a festival ground).
    let halls: [[CrowdPoint]]
    /// People at the same time at the busiest moment: the default, and what the slider moves.
    let defaultPeak: Int
    let peakRange: ClosedRange<Int>
    /// True when `defaultPeak` is an estimate the presenter can move (a festival); false when it
    /// comes from a file (the halls' capacities).
    let peakIsEstimate: Bool
    /// "Tu" and "Prieten" before the presenter taps (mesh layer).
    let defaultYou: CrowdPoint
    let defaultFriend: CrowdPoint
}

extension CrowdLayout {
    /// The DEMO festival ground, in the spirit of a Costinești beach festival: a main stage, three
    /// smaller stages, a food court, an entrance, the beach and the sea on the east side. The
    /// ground is about 21 ha (520 m by 400 m) after the area the owner's reference note gives;
    /// the arrangement is invented and is NOT the official plan. See docs/DECISIONS.md 103.
    static let nibiru: CrowdLayout = {
        func p(_ x: Float, _ y: Float) -> CrowdPoint { CrowdPoint(x, y) }
        func bump(_ h: Float, _ w: Float, _ k: Float) -> CrowdProfile.Bump { .init(hour: h, width: w, height: k) }
        let zones = [
            CrowdZone(id: "main", name: "Main Stage", kind: .stage,
                      shape: .ellipse(centre: p(270, 150), radii: p(150, 95)), density: 0.62,
                      profile: CrowdProfile(base: 0.30, bumps: [bump(18.5, 0.9, 0.35), bump(22.2, 1.5, 1.1)]),
                      label: p(270, 36), dwellMinutes: 74),
            CrowdZone(id: "scena4", name: "Scena 4", kind: .stage,
                      shape: .ellipse(centre: p(462, 125), radii: p(42, 50)), density: 1.4,
                      profile: CrowdProfile(base: 0.15, bumps: [bump(19.2, 1.0, 0.7), bump(23.4, 1.1, 0.9)]),
                      label: p(462, 58), dwellMinutes: 48),
            CrowdZone(id: "scena2", name: "Scena 2", kind: .stage,
                      shape: .ellipse(centre: p(95, 312), radii: p(72, 56)), density: 1.5,
                      profile: CrowdProfile(base: 0.15, bumps: [bump(19.6, 1.0, 0.7), bump(24.6, 1.1, 1.3)]),
                      label: p(95, 392), dwellMinutes: 52),
            CrowdZone(id: "beach", name: "Beach Stage", kind: .stage,
                      shape: .ellipse(centre: p(455, 305), radii: p(62, 52)), density: 1.4,
                      profile: CrowdProfile(base: 0.20, bumps: [bump(17.8, 1.2, 1.0), bump(25.0, 1.0, 1.0)]),
                      label: p(455, 392), dwellMinutes: 61),
            CrowdZone(id: "food", name: "Food court", kind: .food,
                      shape: .ellipse(centre: p(255, 318), radii: p(88, 36)), density: 0.9,
                      profile: CrowdProfile(base: 0.35, bumps: [bump(19.8, 0.8, 0.8), bump(22.9, 0.7, 0.6)]),
                      label: p(255, 372), dwellMinutes: 27),
            CrowdZone(id: "intrare", name: "Intrare", kind: .entrance,
                      shape: .ellipse(centre: p(34, 200), radii: p(30, 68)), density: 0.55,
                      profile: CrowdProfile(base: 0.06, bumps: [bump(17.0, 1.2, 1.4), bump(21.0, 1.6, 0.3)]),
                      label: p(40, 118), dwellMinutes: 9),
        ]
        return CrowdLayout(
            id: "nibiru", name: "Nibiru · Costinești (simulare)", pickerName: "Nibiru · Costinești (simulare)",
            provenance: "amplasare aproximativă, nu planul oficial", isDemoLayout: true,
            bounds: CGRect(x: -20, y: -10, width: 710, height: 430),
            ground: [p(0, 0), p(520, 0), p(520, 410), p(0, 410)],
            sea: [p(590, -10), p(690, -10), p(690, 420), p(590, 420)],
            beach: [p(520, -10), p(590, -10), p(590, 420), p(520, 420)],
            zones: zones,
            bars: [
                CrowdBar(rect: CGRect(x: 175, y: 14, width: 190, height: 14), name: nil),
                CrowdBar(rect: CGRect(x: 432, y: 62, width: 60, height: 9), name: nil),
                CrowdBar(rect: CGRect(x: 58, y: 374, width: 74, height: 10), name: nil),
                CrowdBar(rect: CGRect(x: 425, y: 362, width: 62, height: 9), name: nil),
            ],
            paths: [
                [p(10, 205), p(120, 215), p(190, 245), p(250, 262)],
                [p(300, 190), p(380, 160), p(440, 135)],
                [p(465, 180), p(462, 250)],
                [p(140, 315), p(255, 318), p(390, 305)],
                [p(100, 250), p(150, 215)],
            ],
            markers: [CrowdMarker(point: p(6, 200), name: "Intrare", symbol: "arrow.right.circle.fill")],
            halls: [],
            defaultPeak: 60_000, peakRange: 20_000...150_000, peakIsEstimate: true,
            defaultYou: p(395, 300), defaultFriend: p(290, 322)
        )
    }()
}
