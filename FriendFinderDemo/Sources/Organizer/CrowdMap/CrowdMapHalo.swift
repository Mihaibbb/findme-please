import CoreGraphics
import FriendFinderKit
import Foundation
import simd

extension CrowdLayout {
    /// The HALO layout, read from the venue file (outline, halls, points) and projected to metres
    /// with the same flat projection as the 3D scene and the map layer. The evening profiles and
    /// the share of the capacity that is present are a DEMO.
    ///
    /// Zones are the halls; their capacity and area come from the file. Places, entrances and
    /// paths that another lane may add to the file are not read here yet.
    static func halo(from plan: VenuePlan) -> CrowdLayout {
        let projection = plan.projection
        func point(_ p: VenuePoint) -> CrowdPoint {
            let m = projection.metres(p.coordinate)
            return CrowdPoint(Float(m.east), Float(-m.north))
        }
        func bump(_ h: Float, _ w: Float, _ k: Float) -> CrowdProfile.Bump { .init(hour: h, width: w, height: k) }
        let profiles: [CrowdProfile] = [
            CrowdProfile(base: 0.15, bumps: [bump(21.6, 1.5, 1.2)]),
            CrowdProfile(base: 0.12, bumps: [bump(20.0, 1.0, 0.8), bump(24.3, 1.2, 1.0)]),
            CrowdProfile(base: 0.2, bumps: [bump(22.6, 1.6, 0.9)]),
        ]
        let dwell = [95, 70, 110]
        let zones: [CrowdZone] = plan.zones.enumerated().map { index, zone in
            let polygon = zone.polygon.map(point)
            return CrowdZone(
                id: zone.id, name: zone.name, kind: .hall, shape: .polygon(polygon),
                density: Float(zone.capacity) / Float(max(zone.areaSquareMeters, 1)),
                profile: profiles[index % profiles.count],
                label: point(zone.label), dwellMinutes: dwell[index % dwell.count]
            )
        }
        let outline = plan.outline.map(point)
        var lo = outline.first ?? .zero, hi = lo
        for p in outline { lo = pointwiseMin(lo, p); hi = pointwiseMax(hi, p) }
        let margin: Float = 28
        let bounds = CGRect(x: Double(lo.x - margin), y: Double(lo.y - margin),
                            width: Double(hi.x - lo.x + 2 * margin), height: Double(hi.y - lo.y + 2 * margin))
        // Markers of the file that fall inside the drawing (the car access is far away).
        let markers: [CrowdMarker] = plan.points.compactMap { item in
            let p = point(item.coordinate)
            guard bounds.insetBy(dx: -4, dy: -4).contains(CGPoint(x: Double(p.x), y: Double(p.y))) else { return nil }
            return CrowdMarker(point: p, name: item.name, symbol: item.kind.symbol)
        }
        let capacity = plan.zones.reduce(0) { $0 + $1.capacity }
        let peak = Int((Double(capacity) * 0.85).rounded())
        // "Tu" and "Prieten" start at the two ends of the building, 14 m inside.
        var far = (outline[0], outline[0], Float(0))
        for a in outline { for b in outline where simd_distance(a, b) > far.2 { far = (a, b, simd_distance(a, b)) } }
        let middle = outline.reduce(CrowdPoint.zero, +) / Float(outline.count)
        func inside(_ p: CrowdPoint) -> CrowdPoint { p + simd_normalize(middle - p) * 14 }
        return CrowdLayout(
            id: plan.id, name: plan.name, pickerName: "HALO · simulare",
            provenance: "conturul e real (OpenStreetMap); halele sunt o estimare",
            isDemoLayout: false, bounds: bounds, ground: outline, sea: [], beach: [], zones: zones,
            bars: [], paths: [], markers: markers, halls: zones.map { zone in
                if case let .polygon(points) = zone.shape { return points }
                return []
            },
            defaultPeak: peak, peakRange: peak...peak, peakIsEstimate: false,
            defaultYou: inside(far.0), defaultFriend: inside(far.1)
        )
    }
}
