import Foundation

// Crowd density: how many opted-in phones are in each cell of a fixed ~50 m grid.
//
// This is the one place where something derived from a position leaves the phone in the
// clear: for a user who opted in, and only the index of the cell, under a random token
// that changes every 10 minutes. No name, no group, no exact position.

// MARK: - Grid

/// A cell of the crowd grid, about 50 m by 50 m.
///
/// The grid, exactly (the server and every client must agree on it):
/// - `dLat = sizeMeters / 111_320` degrees; `row = floor(latitude / dLat)`;
/// - the row's centre latitude is `(row + 0.5) * dLat`;
/// - `dLon = dLat / max(0.01, cos(centre latitude))`; `col = floor(longitude / dLon)`.
///
/// Every cell of one row has the same width, so cell boundaries are the inverse of that.
public struct CrowdCell: Sendable, Hashable {
    /// Nominal edge length of a cell, in meters.
    public static let sizeMeters: Double = 50

    /// Meters per degree of latitude used by the grid.
    static let metersPerDegree: Double = 111_320
    /// Lower bound of the cosine of a row's centre latitude, so cells near the poles stay finite.
    static let minimumCosine: Double = 0.01

    /// Degrees of latitude per row.
    static var latitudeStep: Double { sizeMeters / metersPerDegree }

    public let row: Int
    public let col: Int

    public init(row: Int, col: Int) {
        self.row = row
        self.col = col
    }

    /// The cell that contains `coordinate`.
    ///
    /// Latitude is clamped to -90...90 and a longitude outside -180...180 is wrapped into
    /// -180..<180; a non-finite component counts as 0. None of these traps.
    public static func containing(_ coordinate: Coordinate) -> CrowdCell {
        let latitude = sanitizedLatitude(coordinate.latitude)
        let longitude = sanitizedLongitude(coordinate.longitude)
        let row = Int(floor(latitude / latitudeStep))
        let col = Int(floor(longitude / longitudeStep(row: row)))
        return CrowdCell(row: row, col: col)
    }

    /// `"row:col"`, the form used on the wire.
    public var id: String { "\(row):\(col)" }

    /// Parses `"row:col"`: matches `^-?[0-9]{1,7}:-?[0-9]{1,8}$`, otherwise `nil`.
    public init?(id: String) {
        let parts = id.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2,
              let row = Self.parseComponent(parts[0], maxDigits: 7),
              let col = Self.parseComponent(parts[1], maxDigits: 8) else { return nil }
        self.init(row: row, col: col)
    }

    /// The centre of the cell.
    public var center: Coordinate {
        let step = Self.longitudeStep(row: row)
        return Coordinate(
            latitude: (Double(row) + 0.5) * Self.latitudeStep,
            longitude: (Double(col) + 0.5) * step
        )
    }

    /// The four corners: south-west, south-east, north-east, north-west.
    public var corners: [Coordinate] {
        let step = Self.longitudeStep(row: row)
        let south = Double(row) * Self.latitudeStep
        let north = Double(row + 1) * Self.latitudeStep
        let west = Double(col) * step
        let east = Double(col + 1) * step
        return [
            Coordinate(latitude: south, longitude: west),
            Coordinate(latitude: south, longitude: east),
            Coordinate(latitude: north, longitude: east),
            Coordinate(latitude: north, longitude: west)
        ]
    }

    /// Degrees of longitude per column in `row`.
    static func longitudeStep(row: Int) -> Double {
        let centreLatitude = (Double(row) + 0.5) * latitudeStep
        return latitudeStep / max(minimumCosine, cos(centreLatitude * .pi / 180))
    }

    private static func sanitizedLatitude(_ value: Double) -> Double {
        guard value.isFinite else { return 0 }
        return min(90, max(-90, value))
    }

    private static func sanitizedLongitude(_ value: Double) -> Double {
        guard value.isFinite else { return 0 }
        guard value < -180 || value > 180 else { return value }
        var wrapped = (value + 180).truncatingRemainder(dividingBy: 360)
        if wrapped < 0 { wrapped += 360 }
        return wrapped - 180
    }

    private static func parseComponent(_ text: Substring, maxDigits: Int) -> Int? {
        var digits = text.utf8[...]
        var negative = false
        if digits.first == UInt8(ascii: "-") {
            negative = true
            digits = digits.dropFirst()
        }
        guard (1...maxDigits).contains(digits.count) else { return nil }
        var value = 0
        for byte in digits {
            guard byte >= UInt8(ascii: "0"), byte <= UInt8(ascii: "9") else { return nil }
            value = value * 10 + Int(byte - UInt8(ascii: "0"))
        }
        return negative ? -value : value
    }
}

// MARK: - Levels

/// How crowded a cell is, relative to all phones counted in the area around the user.
public enum CrowdLevel: Int, Sendable, Comparable, CaseIterable {
    case quiet
    case moderate
    case busy
    case packed

    /// A cell holding at least this share of the area total is `packed`.
    public static let packedShare: Double = 0.25
    /// A cell holding at least this share of the area total is at least `busy`.
    public static let busyShare: Double = 0.12
    /// A cell holding at least this share of the area total is at least `moderate`.
    public static let moderateShare: Double = 0.05
    /// A cell with fewer phones than this is always `quiet`, whatever its share.
    public static let minimumCountAboveQuiet = 2
    /// A busiest cell with fewer phones than this is measured as if it held this many.
    public static let peakFloor = 20

    /// The total a cell's share is measured against. The area total, unless the area is so wide
    /// that even its busiest cell holds less than `packedShare` of it: then four times the busiest
    /// cell (never less than four times `peakFloor`), so the busiest spot of a large area is still
    /// `packed` and a spot half as busy is still `busy`, instead of every cell looking quiet.
    /// Never above `areaTotal`, so a small or concentrated area is judged exactly as before.
    public static func referenceTotal(areaTotal: Int, busiestCell: Int) -> Int {
        guard areaTotal > 0 else { return 0 }
        let peak = max(busiestCell, peakFloor)
        return min(areaTotal, Int((1 / packedShare).rounded()) * peak)
    }

    /// The level of a cell holding `count` phones out of `share` of the area total.
    /// The only place levels are decided.
    public static func level(count: Int, share: Double) -> CrowdLevel {
        guard count >= minimumCountAboveQuiet else { return .quiet }
        if share >= packedShare { return .packed }
        if share >= busyShare { return .busy }
        if share >= moderateShare { return .moderate }
        return .quiet
    }

    public static func < (lhs: CrowdLevel, rhs: CrowdLevel) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

// MARK: - Snapshot

/// One cell of the crowd layer, ready to draw.
public struct CrowdCellState: Sendable, Equatable, Identifiable {
    public let cell: CrowdCell
    /// Distinct phones counted in the cell.
    public let count: Int
    /// `count` divided by the total it is measured against (the area total, or less for a wide
    /// area, see `CrowdLevel.referenceTotal`), in 0...1.
    public let share: Double
    public let level: CrowdLevel

    public var id: CrowdCell { cell }

    /// Derives `share` and `level` from `count` and the `total` to measure against.
    public init(cell: CrowdCell, count: Int, total: Int) {
        let share = total > 0 ? min(1, max(0, Double(count) / Double(total))) : 0
        self.cell = cell
        self.count = count
        self.share = share
        self.level = CrowdLevel.level(count: count, share: share)
    }
}

/// The crowd layer around the user.
public struct CrowdSnapshot: Sendable, Equatable {
    /// Busiest first: by count descending, then by row and column ascending.
    public let cells: [CrowdCellState]
    /// Phones counted in the cells the backend returned for the area: the sum of the
    /// counts in `cells`. Cells the backend hides for being below its minimum count are
    /// not included.
    public let total: Int
    /// When the counts were fetched (phone time); `nil` for `empty`.
    public let updatedAt: Date?

    public static let empty = CrowdSnapshot(cells: [], total: 0, updatedAt: nil)

    public init(cells: [CrowdCellState], total: Int, updatedAt: Date?) {
        self.cells = cells
        self.total = total
        self.updatedAt = updatedAt
    }

    /// Builds the layer from server counts, ordered busiest first. Cells with a count of 0
    /// or less are left out.
    public init(counts: CrowdCounts, updatedAt: Date) {
        let total = max(0, counts.total)
        let busiest = counts.cells.map(\.count).max() ?? 0
        let reference = CrowdLevel.referenceTotal(areaTotal: total, busiestCell: busiest)
        let states = counts.cells
            .filter { $0.count > 0 }
            .map { CrowdCellState(cell: $0.cell, count: $0.count, total: reference) }
            .sorted { lhs, rhs in
                if lhs.count != rhs.count { return lhs.count > rhs.count }
                if lhs.cell.row != rhs.cell.row { return lhs.cell.row < rhs.cell.row }
                return lhs.cell.col < rhs.cell.col
            }
        self.init(cells: states, total: total, updatedAt: updatedAt)
    }
}

// MARK: - Service

/// One report: the anonymous phone that currently calls itself `token` is in `cell` now.
public struct CrowdReport: Sendable, Equatable {
    public let cell: CrowdCell
    /// 32 lowercase hex characters (16 random bytes), replaced every 10 minutes.
    public let token: String

    public init(cell: CrowdCell, token: String) {
        self.cell = cell
        self.token = token
    }
}

/// The server's counts for a square of cells.
public struct CrowdCounts: Sendable, Equatable {
    public struct CellCount: Sendable, Equatable {
        public let cell: CrowdCell
        public let count: Int

        public init(cell: CrowdCell, count: Int) {
            self.cell = cell
            self.count = count
        }
    }

    /// Distinct phones whose latest report is in the square and recent.
    public let total: Int
    /// Cells at or above the server's minimum count, as the server listed them.
    public let cells: [CellCount]
    /// The server's clock when it answered.
    public let serverTime: Date

    public init(total: Int, cells: [CellCount], serverTime: Date) {
        self.total = total
        self.cells = cells
        self.serverTime = serverTime
    }
}

/// The crowd backend, supplied by the host app (for example `HTTPCrowdService`).
public protocol CrowdService: Sendable {
    /// Sends reports. The caller decides the cadence; implementations do not retry.
    func report(_ reports: [CrowdReport]) async throws

    /// Fetches the counts for the square of cells `row ± radius`, `col ± radius` around `cell`.
    func counts(around cell: CrowdCell, radius: Int) async throws -> CrowdCounts
}
