import FriendFinderKit
import Foundation

/// A flat east/north plane in metres around one origin. At the size of a venue (a few hundred
/// metres) the flattening is off by far less than a GPS fix, so the maths below stays plain.
struct LocalProjection: Equatable, Sendable {
    let origin: Coordinate
    private let metresPerDegreeLatitude = 111_320.0
    private var metresPerDegreeLongitude: Double { metresPerDegreeLatitude * cos(origin.latitude * .pi / 180) }

    init(origin: Coordinate) {
        self.origin = origin
    }

    /// East and north of `coordinate`, in metres from the origin.
    func metres(_ coordinate: Coordinate) -> (east: Double, north: Double) {
        (
            (coordinate.longitude - origin.longitude) * metresPerDegreeLongitude,
            (coordinate.latitude - origin.latitude) * metresPerDegreeLatitude
        )
    }

    /// The inverse of `metres`.
    func coordinate(east: Double, north: Double) -> Coordinate {
        Coordinate(
            latitude: origin.latitude + north / metresPerDegreeLatitude,
            longitude: origin.longitude + east / metresPerDegreeLongitude
        )
    }
}

/// Pure polygon helpers on coordinates. No view, no state.
enum VenueGeometry {
    /// True when `point` is inside `polygon` (even-odd rule; a point on an edge may count either way).
    static func contains(_ polygon: [Coordinate], _ point: Coordinate) -> Bool {
        guard polygon.count >= 3, let first = polygon.first else { return false }
        let projection = LocalProjection(origin: first)
        let p = projection.metres(point)
        let ring = polygon.map { projection.metres($0) }
        var inside = false
        var j = ring.count - 1
        for i in ring.indices {
            let a = ring[i], b = ring[j]
            if (a.north > p.north) != (b.north > p.north),
               p.east < (b.east - a.east) * (p.north - a.north) / (b.north - a.north) + a.east {
                inside.toggle()
            }
            j = i
        }
        return inside
    }

    /// The centre of mass of `polygon`; the mean of its corners for a polygon with no area.
    static func centroid(of polygon: [Coordinate]) -> Coordinate? {
        guard let first = polygon.first else { return nil }
        let projection = LocalProjection(origin: first)
        let ring = polygon.map { projection.metres($0) }
        var doubleArea = 0.0, cx = 0.0, cy = 0.0
        for i in ring.indices {
            let a = ring[i], b = ring[(i + 1) % ring.count]
            let cross = a.east * b.north - b.east * a.north
            doubleArea += cross
            cx += (a.east + b.east) * cross
            cy += (a.north + b.north) * cross
        }
        guard abs(doubleArea) > 1e-6 else {
            let count = Double(ring.count)
            return projection.coordinate(east: ring.map(\.east).reduce(0, +) / count, north: ring.map(\.north).reduce(0, +) / count)
        }
        return projection.coordinate(east: cx / (3 * doubleArea), north: cy / (3 * doubleArea))
    }

    /// Metres from `point` to the nearest edge of `polygon`; 0 when it is inside.
    static func distance(from point: Coordinate, to polygon: [Coordinate]) -> Double {
        guard let first = polygon.first else { return .infinity }
        if contains(polygon, point) { return 0 }
        let projection = LocalProjection(origin: first)
        let p = projection.metres(point)
        let ring = polygon.map { projection.metres($0) }
        var best = Double.infinity
        for i in ring.indices {
            let a = ring[i], b = ring[(i + 1) % ring.count]
            let dx = b.east - a.east, dy = b.north - a.north
            let lengthSquared = dx * dx + dy * dy
            let t = lengthSquared > 0 ? min(1, max(0, ((p.east - a.east) * dx + (p.north - a.north) * dy) / lengthSquared)) : 0
            let ex = a.east + t * dx - p.east, ey = a.north + t * dy - p.north
            best = min(best, (ex * ex + ey * ey).squareRoot())
        }
        return best
    }

    /// The smallest rectangle that holds `polygon`: the compass heading of its longer side in
    /// 0..<180 (a line has no front or back) and both side lengths in metres, longer first.
    /// `nil` for fewer than 3 points.
    static func orientedBox(of polygon: [Coordinate]) -> (heading: Double, length: Double, width: Double)? {
        guard polygon.count >= 3, let first = polygon.first else { return nil }
        let projection = LocalProjection(origin: first)
        let ring = polygon.map { projection.metres($0) }
        var best: (area: Double, heading: Double, length: Double, width: Double)?
        for i in ring.indices {
            let a = ring[i], b = ring[(i + 1) % ring.count]
            guard hypot(b.east - a.east, b.north - a.north) > 0.01 else { continue }
            let angle = atan2(b.north - a.north, b.east - a.east)
            let (c, s) = (cos(angle), sin(angle))
            // Along this edge and across it.
            let along = ring.map { $0.east * c + $0.north * s }
            let across = ring.map { -$0.east * s + $0.north * c }
            guard let alongMin = along.min(), let alongMax = along.max(), let acrossMin = across.min(), let acrossMax = across.max() else { continue }
            let alongSize = alongMax - alongMin, acrossSize = acrossMax - acrossMin
            let area = alongSize * acrossSize
            if best == nil || area < best!.area {
                // The longer side, as a compass heading (clockwise from north).
                let axis = alongSize >= acrossSize ? angle : angle + .pi / 2
                best = (area, 90 - axis * 180 / .pi, max(alongSize, acrossSize), min(alongSize, acrossSize))
            }
        }
        guard let best else { return nil }
        let wrapped = best.heading.truncatingRemainder(dividingBy: 180)
        return (wrapped < 0 ? wrapped + 180 : wrapped, best.length, best.width)
    }

    /// How far `polygon` reaches east-west and north-south, in metres.
    static func extent(of polygon: [Coordinate]) -> (east: Double, north: Double) {
        guard let first = polygon.first else { return (0, 0) }
        let projection = LocalProjection(origin: first)
        let ring = polygon.map { projection.metres($0) }
        let east = ring.map(\.east), north = ring.map(\.north)
        return ((east.max() ?? 0) - (east.min() ?? 0), (north.max() ?? 0) - (north.min() ?? 0))
    }
}

extension VenuePlan {
    /// The hall that contains `coordinate`, if any.
    func zone(containing coordinate: Coordinate) -> Zone? {
        zones.first { VenueGeometry.contains($0.polygon.map(\.coordinate), coordinate) }
    }

    /// Metres from `coordinate` to the building's outline; 0 inside it.
    func distanceToVenue(from coordinate: Coordinate) -> Double {
        VenueGeometry.distance(from: coordinate, to: outlineCoordinates)
    }

    /// Metres from `coordinate` to the centre of the building.
    func distanceToCenter(from coordinate: Coordinate) -> Double {
        Geo.distanceMeters(from: coordinate, to: centerCoordinate)
    }

    /// The plane in metres around the middle of the building.
    var projection: LocalProjection { LocalProjection(origin: centerCoordinate) }
}
