import Foundation

extension CrowdCell {
    /// The most cells `cells(covering:radiusMeters:)` returns (the server's limit for a place).
    public static let maximumCoverCount = 400
    /// The largest radius `cells(covering:radiusMeters:)` honours, in meters.
    public static let maximumCoverRadius: Double = 500

    /// Every grid cell whose rectangle intersects the circle of `radiusMeters` around `center`,
    /// sorted by row, then column. Never empty: the cell containing `center` is always included.
    ///
    /// A cell intersects when the point of its rectangle nearest to `center` (latitude and
    /// longitude clamped into the cell's bounds) is within `radiusMeters` by
    /// `Geo.distanceMeters`. The radius is clamped to 0...500 m (a non-finite one counts as 0);
    /// should more than 400 cells qualify, the 400 nearest are kept. The center is sanitized
    /// as `containing(_:)` does. Cells are not wrapped across the 180th meridian.
    public static func cells(covering center: Coordinate, radiusMeters: Double) -> [CrowdCell] {
        let latitude = center.latitude.isFinite ? min(90, max(-90, center.latitude)) : 0
        let longitude = Self.wrappedLongitude(center.longitude)
        let origin = Coordinate(latitude: latitude, longitude: longitude)
        let own = containing(origin)
        let radius = radiusMeters.isFinite ? min(maximumCoverRadius, max(0, radiusMeters)) : 0

        // Bounds a little generous on purpose (fewer meters per degree than either the grid
        // or the haversine uses); the exact test below decides.
        let metersPerDegreeBound = 111_000.0
        let latitudeSpan = radius / metersPerDegreeBound
        let minRow = Int(floor(max(-90, latitude - latitudeSpan) / latitudeStep))
        let maxRow = Int(floor(min(90, latitude + latitudeSpan) / latitudeStep))

        var found: [(cell: CrowdCell, distance: Double)] = []
        for row in minRow...max(minRow, maxRow) {
            let south = Double(row) * latitudeStep
            let north = Double(row + 1) * latitudeStep
            let nearestLatitude = min(north, max(south, latitude))
            let widestLatitude = min(90, max(abs(south), abs(north)))
            let cosine = max(1e-6, cos(widestLatitude * .pi / 180))
            let longitudeSpan = min(180, radius / (metersPerDegreeBound * cosine))
            let step = longitudeStep(row: row)
            let minCol = Int(floor((longitude - longitudeSpan) / step))
            let maxCol = Int(floor((longitude + longitudeSpan) / step))
            guard minCol <= maxCol else { continue }
            for col in minCol...maxCol {
                let west = Double(col) * step
                let east = Double(col + 1) * step
                let nearest = Coordinate(latitude: nearestLatitude, longitude: min(east, max(west, longitude)))
                let distance = Geo.distanceMeters(from: origin, to: nearest)
                if distance <= radius {
                    found.append((CrowdCell(row: row, col: col), distance))
                }
            }
        }

        if !found.contains(where: { $0.cell == own }) {
            found.append((own, 0))
        }
        var cells: [CrowdCell]
        if found.count > maximumCoverCount {
            let nearest = found.sorted { lhs, rhs in
                if lhs.cell == own { return rhs.cell != own }
                if rhs.cell == own { return false }
                return lhs.distance < rhs.distance
            }
            cells = nearest.prefix(maximumCoverCount).map(\.cell)
        } else {
            cells = found.map(\.cell)
        }
        cells.sort { ($0.row, $0.col) < ($1.row, $1.col) }
        return cells
    }

    private static func wrappedLongitude(_ value: Double) -> Double {
        guard value.isFinite else { return 0 }
        guard value < -180 || value > 180 else { return value }
        var wrapped = (value + 180).truncatingRemainder(dividingBy: 360)
        if wrapped < 0 { wrapped += 360 }
        return wrapped - 180
    }
}
