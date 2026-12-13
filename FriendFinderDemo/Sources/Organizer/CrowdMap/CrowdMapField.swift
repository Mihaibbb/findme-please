import Foundation

/// A small deterministic random source (SplitMix64): the same seed always draws the same dots,
/// so a screenshot and a rerun agree.
struct CrowdRandom: Sendable {
    private var state: UInt64
    init(seed: UInt64) { state = seed &+ 0x9E37_79B9_7F4A_7C15 }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    /// 0..<1
    mutating func unit() -> Float { Float(next() >> 40) / Float(1 << 24) }
}

/// The crowd as COUNTS per 50 m cell through a simulated evening, and the dots that draw them.
///
/// PRIVACY: every dot is DRAWN from a count. It is not a person and not a position: its place
/// inside the cell is a seeded random draw, and which dots show is decided by the count alone.
/// A cell under `reportingThreshold` (10, like every page of the organizer) shows nothing ("sub 10"), as the backend hides small
/// cells. Decision 42 stands: the organizer sees numbers, not persons.
///
/// The field is a DEMO: counts follow the layout's zones and their evening profiles. It is built
/// once per layout and peak; nothing here allocates while the map is drawn.
final class CrowdField: @unchecked Sendable {
    /// The backend's crowd cells are 50 m (`CrowdCell.sizeMeters`).
    static let defaultCellSize: Float = 50
    /// 16:00 to 02:00, one value per simulated minute.
    static let minuteCount = 601
    static let firstHour: Float = 16
    /// Cells under this many people show nothing.
    static let reportingThreshold: Int32 = 10
    /// About the most dots the map draws.
    static let dotBudget = 28_000
    /// The open ground between the zones holds this much of a full zone cell's weight: people walking, queueing, resting.
    static let ambientShare: Float = 0.12

    struct Cell: Sendable {
        let centre: CrowdPoint
        /// Index of the zone this cell belongs to, -1 for open ground.
        let zone: Int
    }

    let layout: CrowdLayout
    let peak: Int
    /// 50 m, except in a building smaller than three such cells (HALO): see `CrowdLayout.cellSize`.
    let cellSize: Float
    let cells: [Cell]
    /// People per dot: shown in the legend.
    let dotValue: Int
    /// counts[minute * cells.count + cell]
    private let counts: [Int32]
    /// The largest count of any cell at any minute: the scale of the colours.
    let heatScale: Int32
    /// Dot positions of cell i: poolX/poolY[poolStart[i] ..< poolStart[i + 1]]; metres.
    let poolStart: [Int32]
    let poolX: [Float]
    let poolY: [Float]
    /// The most people there are at once.
    let busiestMinute: Int
    let peakTotal: Int
    let seed: UInt64
    /// The grid of candidate cells: cell index at [row * gridCols + col], -1 where none.
    private let grid: [Int32]
    private let gridCols: Int
    private let gridRows: Int
    private let gridOrigin: CrowdPoint

    static func hour(ofMinute m: Int) -> Float { firstHour + Float(m) / 60 }

    /// The share of the peak present at `hour`: arrivals build up, then the night thins out.
    static func attendance(at hour: Float) -> Float {
        let z = (hour - 22.3) / 2.7
        return 0.10 + 0.90 * exp(-0.5 * z * z)
    }

    init(layout: CrowdLayout, peak: Int, seed: UInt64 = 20_261_213) {
        self.layout = layout
        self.peak = peak
        self.seed = seed
        let size = layout.cellSize
        cellSize = size
        let lo = CrowdPoint(Float(layout.bounds.minX), Float(layout.bounds.minY))
        let hi = CrowdPoint(Float(layout.bounds.maxX), Float(layout.bounds.maxY))
        let cols = Int(((hi.x - lo.x) / size).rounded(.up)), rows = Int(((hi.y - lo.y) / size).rounded(.up))
        let zones = layout.zones
        let ground = layout.ground

        // Weight of each zone in each candidate cell: the mean of a 3 x 3 sample of its shape.
        var cellsOut: [Cell] = []
        var zoneWeights: [[Float]] = []       // [cell][zone]
        var ambient: [Float] = []
        var gridOut = [Int32](repeating: -1, count: cols * rows)
        for r in 0..<rows {
            for c in 0..<cols {
                let x0 = lo.x + Float(c) * size, y0 = lo.y + Float(r) * size
                var zw = [Float](repeating: 0, count: zones.count)
                var amb: Float = 0
                for sy in 0..<3 {
                    for sx in 0..<3 {
                        let x = x0 + (Float(sx) + 0.5) * size / 3, y = y0 + (Float(sy) + 0.5) * size / 3
                        for (i, z) in zones.enumerated() { zw[i] += z.shape.weight(x, y) * z.density / 9 }
                        if CrowdShape.contains(ground, x, y) { amb += 1.0 / 9 }
                    }
                }
                let total = zw.reduce(0, +) + amb
                guard total > 0.01 else { continue }
                var best = -1
                var bestValue = amb * 0.05
                for i in zones.indices where zw[i] > bestValue { best = i; bestValue = zw[i] }
                gridOut[r * cols + c] = Int32(cellsOut.count)
                cellsOut.append(Cell(centre: CrowdPoint(x0 + size / 2, y0 + size / 2), zone: best))
                zoneWeights.append(zw)
                ambient.append(amb)
            }
        }
        cells = cellsOut
        grid = gridOut; gridCols = cols; gridRows = rows; gridOrigin = lo
        let n = cellsOut.count

        // Counts per cell per minute.
        var table = [Int32](repeating: 0, count: CrowdField.minuteCount * n)
        var cellMax = [Int32](repeating: 0, count: n)
        var busiest = 0, busiestTotal = 0
        var raw = [Float](repeating: 0, count: n)
        for m in 0..<CrowdField.minuteCount {
            let hour = CrowdField.hour(ofMinute: m)
            let levels = zones.map { max(0, $0.profile.level(at: hour)) }
            var sum: Float = 0
            for i in 0..<n {
                var v = ambient[i] * CrowdField.ambientShare
                for z in zones.indices { v += zoneWeights[i][z] * levels[z] }
                raw[i] = v
                sum += v
            }
            let target = Float(peak) * CrowdField.attendance(at: hour)
            let scale = sum > 0 ? target / sum : 0
            var total = 0
            for i in 0..<n {
                let v = Int32((raw[i] * scale).rounded())
                table[m * n + i] = v
                cellMax[i] = max(cellMax[i], v)
                total += Int(v)
            }
            if total > busiestTotal { busiestTotal = total; busiest = m }
        }
        counts = table
        busiestMinute = busiest
        peakTotal = busiestTotal
        heatScale = max(1, cellMax.max() ?? 1)

        // Dot pools: as many seeded positions per cell as its busiest minute needs.
        let sumMax = cellMax.reduce(0) { $0 + Int($1) }
        let value = max(1, Int((Double(sumMax) / Double(CrowdField.dotBudget)).rounded(.up)))
        dotValue = value
        var starts = [Int32](repeating: 0, count: n + 1)
        var xs: [Float] = [], ys: [Float] = []
        xs.reserveCapacity(CrowdField.dotBudget + n)
        ys.reserveCapacity(CrowdField.dotBudget + n)
        for i in 0..<n {
            let need = (Int(cellMax[i]) + value - 1) / value
            var rng = CrowdRandom(seed: seed ^ UInt64(i + 1) &* 0x2545_F491_4F6C_DD1D)
            for _ in 0..<need {
                // A cell that barely touches its zone may find no place for a dot: it draws fewer.
                guard let p = CrowdField.samplePoint(cell: cellsOut[i], size: size, zones: zones, ground: ground, rng: &rng) else { continue }
                xs.append(p.x); ys.append(p.y)
            }
            starts[i + 1] = Int32(xs.count)
        }
        poolStart = starts; poolX = xs; poolY = ys
    }

    /// A seeded point inside `cell`, thinned by the shape of the cell's zone so that blobs have
    /// soft ellipse edges instead of square ones.
    static func samplePoint(cell: Cell, size cellSize: Float, zones: [CrowdZone], ground: [CrowdPoint], rng: inout CrowdRandom) -> CrowdPoint? {
        for _ in 0..<24 {
            let x = cell.centre.x + (rng.unit() - 0.5) * cellSize * 1.15
            let y = cell.centre.y + (rng.unit() - 0.5) * cellSize * 1.15
            let w: Float = cell.zone >= 0
                ? zones[cell.zone].shape.weight(x, y)
                : (CrowdShape.contains(ground, x, y) ? 1 : 0)
            if rng.unit() < w { return CrowdPoint(x, y) }
        }
        return nil
    }

    // MARK: Reading the counts

    /// The count at a point, blended between the four nearest cell centres, so that colours
    /// fade across cell borders instead of showing 50 m squares.
    func smoothCount(minute: Int, x: Float, y: Float) -> Float {
        let size = cellSize
        let fx = (x - gridOrigin.x) / size - 0.5, fy = (y - gridOrigin.y) / size - 0.5
        let c0 = Int(fx.rounded(.down)), r0 = Int(fy.rounded(.down))
        let tx = fx - Float(c0), ty = fy - Float(r0)
        let base = min(max(minute, 0), CrowdField.minuteCount - 1) * cells.count
        var sum: Float = 0
        // Unrolled on purpose: this runs once per dot and must not allocate.
        @inline(__always) func at(_ r: Int, _ c: Int, _ w: Float) -> Float {
            guard r >= 0, r < gridRows, c >= 0, c < gridCols else { return 0 }
            let index = Int(grid[r * gridCols + c])
            return index >= 0 ? w * Float(counts[base + index]) : 0
        }
        sum += at(r0, c0, (1 - tx) * (1 - ty))
        sum += at(r0, c0 + 1, tx * (1 - ty))
        sum += at(r0 + 1, c0, (1 - tx) * ty)
        sum += at(r0 + 1, c0 + 1, tx * ty)
        return sum
    }

    func count(minute: Int, cell: Int) -> Int32 { counts[min(max(minute, 0), CrowdField.minuteCount - 1) * cells.count + cell] }

    /// People shown at `minute` (cells under the threshold excluded: they show nothing).
    func total(minute: Int) -> Int {
        var sum = 0
        let base = min(max(minute, 0), CrowdField.minuteCount - 1) * cells.count
        for i in cells.indices where counts[base + i] >= CrowdField.reportingThreshold { sum += Int(counts[base + i]) }
        return sum
    }

    /// People in the zone at `minute`; `nil` when the zone is under the reporting threshold.
    func zoneCount(_ zone: Int, minute: Int) -> Int {
        var sum = 0
        let base = min(max(minute, 0), CrowdField.minuteCount - 1) * cells.count
        for i in cells.indices where cells[i].zone == zone && counts[base + i] >= CrowdField.reportingThreshold {
            sum += Int(counts[base + i])
        }
        return sum
    }

    /// Per-zone counts at `minute`.
    func zoneCounts(minute: Int) -> [Int] { layout.zones.indices.map { zoneCount($0, minute: minute) } }

    /// The busiest zone at `minute`, if any is above the threshold.
    func busiestZone(minute: Int) -> (index: Int, count: Int)? {
        let all = zoneCounts(minute: minute)
        guard let best = all.indices.max(by: { all[$0] < all[$1] }), all[best] > 0 else { return nil }
        return (best, all[best])
    }

    /// The most people in the evening, counted from the cells that show (the headline "Vârf azi").
    var dayPeak: Int { total(minute: busiestMinute) }

    /// The count of one zone over the hour before `minute`, one value per 5 minutes.
    func zoneSeries(_ zone: Int, endingAt minute: Int) -> [(minute: Int, count: Int)] {
        stride(from: max(0, minute - 60), through: minute, by: 5).map { ($0, zoneCount(zone, minute: $0)) }
    }

    /// The zone whose shape holds the point, if any (for a tap).
    func zone(at point: CrowdPoint) -> Int? {
        var best: (Int, Float)?
        for (i, z) in layout.zones.enumerated() {
            let w = z.shape.weight(point.x, point.y)
            if w > 0.3, w > (best?.1 ?? 0) { best = (i, w) }
        }
        return best?.0
    }
}

enum CrowdClock {
    /// "21:10" for a simulated minute (0 = 16:00).
    static func text(minute: Int) -> String {
        let total = (16 * 60 + minute) % (24 * 60)
        return String(format: "%02d:%02d", total / 60, total % 60)
    }
}
