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
    /// Edge of a crowd cell in metres: 50 like the backend's, but 12 for a building of about
    /// 80 m (HALO), where three 50 m cells could not tell the halls apart. A generated field only.
    var cellSize: Float { isDemoLayout ? 50 : 12 }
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
    /// ground is about 21 ha (460 m by 460 m) after the area the owner's reference note gives;
    /// the arrangement is invented and is NOT the official plan. See docs/DECISIONS.md 103.
    static let nibiru: CrowdLayout = {
        func p(_ x: Float, _ y: Float) -> CrowdPoint { CrowdPoint(x, y) }
        func bump(_ h: Float, _ w: Float, _ k: Float) -> CrowdProfile.Bump { .init(hour: h, width: w, height: k) }
        let zones = [
            CrowdZone(id: "main", name: "Main Stage", kind: .stage,
                      shape: .ellipse(centre: p(235, 135), radii: p(135, 86)), density: 0.62,
                      profile: CrowdProfile(base: 0.30, bumps: [bump(18.5, 0.9, 0.35), bump(22.2, 1.5, 1.1)]),
                      label: p(235, 44), dwellMinutes: 74),
            CrowdZone(id: "scena4", name: "Scena 4", kind: .stage,
                      shape: .ellipse(centre: p(402, 150), radii: p(40, 48)), density: 1.4,
                      profile: CrowdProfile(base: 0.15, bumps: [bump(19.2, 1.0, 0.7), bump(23.4, 1.1, 0.9)]),
                      label: p(402, 88), dwellMinutes: 48),
            CrowdZone(id: "scena2", name: "Scena 2", kind: .stage,
                      shape: .ellipse(centre: p(80, 340), radii: p(66, 52)), density: 1.5,
                      profile: CrowdProfile(base: 0.15, bumps: [bump(19.6, 1.0, 0.7), bump(24.6, 1.1, 1.3)]),
                      label: p(80, 438), dwellMinutes: 52),
            CrowdZone(id: "beach", name: "Beach Stage", kind: .stage,
                      shape: .ellipse(centre: p(378, 345), radii: p(58, 48)), density: 1.4,
                      profile: CrowdProfile(base: 0.20, bumps: [bump(17.8, 1.2, 1.0), bump(25.0, 1.0, 1.0)]),
                      label: p(378, 438), dwellMinutes: 61),
            CrowdZone(id: "food", name: "Food court", kind: .food,
                      shape: .ellipse(centre: p(228, 328), radii: p(80, 32)), density: 0.9,
                      profile: CrowdProfile(base: 0.35, bumps: [bump(19.8, 0.8, 0.8), bump(22.9, 0.7, 0.6)]),
                      label: p(228, 392), dwellMinutes: 27),
            CrowdZone(id: "intrare", name: "Intrare", kind: .entrance,
                      shape: .ellipse(centre: p(30, 215), radii: p(28, 58)), density: 0.55,
                      profile: CrowdProfile(base: 0.06, bumps: [bump(17.0, 1.2, 1.4), bump(21.0, 1.6, 0.3)]),
                      label: p(50, 150), dwellMinutes: 9),
        ]
        return CrowdLayout(
            id: "nibiru", name: "Nibiru · Costinești (simulare)", pickerName: "Nibiru · Costinești (simulare)",
            provenance: "amplasare aproximativă, nu planul oficial", isDemoLayout: true,
            bounds: CGRect(x: -14, y: -8, width: 488, height: 612),
            ground: [p(0, 0), p(460, 0), p(460, 460), p(0, 460)],
            sea: [p(-14, 506), p(474, 506), p(474, 604), p(-14, 604)],
            beach: [p(-14, 460), p(474, 460), p(474, 506), p(-14, 506)],
            zones: zones,
            bars: [
                CrowdBar(rect: CGRect(x: 140, y: 14, width: 190, height: 14), name: nil),
                CrowdBar(rect: CGRect(x: 372, y: 62, width: 60, height: 9), name: nil),
                CrowdBar(rect: CGRect(x: 44, y: 400, width: 74, height: 10), name: nil),
                CrowdBar(rect: CGRect(x: 346, y: 400, width: 62, height: 9), name: nil),
            ],
            paths: [
                [p(6, 218), p(100, 222), p(160, 250), p(228, 300)],
                [p(280, 170), p(350, 150), p(380, 140)],
                [p(402, 200), p(390, 290)],
                [p(110, 340), p(228, 330), p(330, 340)],
                [p(60, 280), p(100, 235)],
            ],
            markers: [CrowdMarker(point: p(5, 215), name: "", symbol: "arrow.right.circle.fill")],
            halls: [],
            defaultPeak: 60_000, peakRange: 20_000...150_000, peakIsEstimate: true,
            defaultYou: p(356, 322), defaultFriend: p(222, 338)
        )
    }()
}
