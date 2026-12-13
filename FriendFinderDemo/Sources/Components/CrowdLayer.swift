import FriendFinderKit
import MapKit
import SwiftUI

/// The crowd layer's look, shared by the map, the radar, the legend and the place pins.
///
/// A crowded spot is a small round badge with a group of people in it: yellow, orange or red by
/// level. Colour is never the only clue: the badge grows a little with the level (26, 30, 34 pt,
/// always smaller than a friend's disc) and the glyph shows two people for the lowest level and
/// three for the two higher ones. Quiet cells are not drawn.
enum CrowdStyle {
    static let moderate = Color(red: 0.98, green: 0.78, blue: 0.06)
    static let busy = Color(red: 0.90, green: 0.40, blue: 0.02)
    static let packed = Color(red: 0.82, green: 0.12, blue: 0.14)
    /// A calm slate for quiet places, which have no crowd tint.
    static let quiet = Color(red: 0.38, green: 0.49, blue: 0.55)

    /// The tint of a cell or a place at `level`.
    static func color(_ level: CrowdLevel) -> Color {
        switch level {
        case .quiet: quiet
        case .moderate: moderate
        case .busy: busy
        case .packed: packed
        }
    }

    /// The glyph on top of `color(level)`: near-black on yellow, white on the darker tints.
    static func glyphColor(_ level: CrowdLevel) -> Color {
        level == .moderate ? Color(red: 0.22, green: 0.15, blue: 0) : .white
    }

    /// Two people for the lowest level shown, three for the two above it.
    static func symbol(_ level: CrowdLevel) -> String {
        level <= .moderate ? "person.2.fill" : "person.3.fill"
    }

    /// The badge's diameter in points; never above a friend's disc (`FriendMarker.discSize`).
    static func badgeSize(_ level: CrowdLevel) -> CGFloat {
        switch level {
        case .quiet, .moderate: 26
        case .busy: 30
        case .packed: 34
        }
    }

    /// The levels the layer draws, lowest first.
    static let drawnLevels: [CrowdLevel] = [.moderate, .busy, .packed]

    /// The cells worth drawing: every one above quiet.
    static func drawnCells(_ snapshot: CrowdSnapshot) -> [CrowdCellState] {
        snapshot.cells.filter { $0.level > .quiet }
    }
}

/// One crowd badge: the group glyph on its level colour, with a white edge like the other pins.
/// Not an accessibility element: the legend and the list describe the crowd.
struct CrowdBadge: View {
    let level: CrowdLevel
    /// 1 on the map; the legend draws it smaller.
    var scale: CGFloat = 1

    var body: some View {
        let size = CrowdStyle.badgeSize(level) * scale
        Circle()
            .fill(CrowdStyle.color(level))
            .overlay(Circle().strokeBorder(.white, lineWidth: 2 * scale))
            .overlay {
                Image(systemName: CrowdStyle.symbol(level))
                    .font(.system(size: size * 0.44, weight: .bold))
                    .foregroundStyle(CrowdStyle.glyphColor(level))
            }
            .frame(width: size, height: size)
            .shadow(color: .black.opacity(0.3), radius: 2, y: 1)
            .accessibilityHidden(true)
    }
}

/// One badge to draw: the merge of one or more crowd cells.
struct CrowdIcon: Identifiable, Equatable {
    let id: String
    let coordinate: Coordinate
    /// The highest level among the cells merged into this icon.
    let level: CrowdLevel
    /// The phones in the cells merged into this icon (at least one per cell).
    let weight: Double
}

/// A badge and where it is on screen, before it steps aside for a disc or a pin.
struct CrowdSpot: Equatable {
    let icon: CrowdIcon
    let point: CGPoint
}

/// Merges neighbouring crowd cells into one icon when the map is zoomed out, so the layer stays
/// readable and cheap: at most `maxIcons` icons are visible, whatever the number of cells, and no
/// two are closer than `spacing` on screen.
enum CrowdClusters {
    static let maxIcons = 40
    /// Icons are at least this far apart on screen, in points: the largest badge
    /// (`CrowdStyle.badgeSize(.packed)`) and a gap of 4.
    static let spacing: CGFloat = 38

    /// The side, in cells, of the blocks that cells are merged in: the smallest power of two whose
    /// blocks are `spacing` points wide on screen, given how wide one cell is.
    static func blockSide(cellPoints: CGFloat) -> Int {
        guard cellPoints.isFinite, cellPoints > 0 else { return 1 }
        var side = 1
        while CGFloat(side) * cellPoints < spacing, side < 4096 { side *= 2 }
        return side
    }

    /// One icon per block of `side` x `side` cells that holds a cell: placed at the average of the
    /// cells' centres weighted by their phone counts, at the highest of their levels. With a side
    /// of 1 the icon is a cell's own centre. The blocks are fixed in the grid, not on the screen,
    /// so icons do not jump about while the map is panned.
    static func merge(_ cells: [CrowdCellState], side: Int) -> [CrowdIcon] {
        struct Block {
            var latitude = 0.0, longitude = 0.0, weight = 0.0
            var level = CrowdLevel.quiet
        }
        var blocks: [[Int]: Block] = [:]
        for state in cells where state.level > .quiet {
            let key = [floorDiv(state.cell.row, side), floorDiv(state.cell.col, side)]
            let centre = state.cell.center
            let weight = Double(max(1, state.count))
            var block = blocks[key] ?? Block()
            block.latitude += centre.latitude * weight
            block.longitude += centre.longitude * weight
            block.weight += weight
            block.level = max(block.level, state.level)
            blocks[key] = block
        }
        return blocks.map { key, block in
            CrowdIcon(
                id: "\(side)/\(key[0]):\(key[1])",
                coordinate: Coordinate(latitude: block.latitude / block.weight, longitude: block.longitude / block.weight),
                level: block.level,
                weight: block.weight
            )
        }
        .sorted { $0.id < $1.id }
    }

    /// Of the items that sit closer than `spacing` to each other, only the strongest is kept (the
    /// highest level, then the most phones, then the first): blocks are fixed in the grid, so two
    /// icons of neighbouring blocks can still end up next to each other. The strongest of a group
    /// has the group's highest level, so nothing is lost by dropping the others. Strongest first.
    static func separated(_ items: [(point: CGPoint, level: CrowdLevel, weight: Double)]) -> [Int] {
        let order = items.indices.sorted { a, b in
            if items[a].level != items[b].level { return items[a].level > items[b].level }
            if items[a].weight != items[b].weight { return items[a].weight > items[b].weight }
            return a < b
        }
        var kept: [Int] = []
        for index in order {
            let point = items[index].point
            if kept.contains(where: { hypot(items[$0].point.x - point.x, items[$0].point.y - point.y) < spacing }) { continue }
            kept.append(index)
        }
        return kept
    }

    /// The badges to draw: the cells merged for the zoom, then only those whose `project`ion falls
    /// in `visible`, kept `spacing` apart, merged more coarsely while more than `maxIcons` would
    /// show. Strongest first.
    static func spots(
        _ cells: [CrowdCellState], cellPoints: CGFloat, visible: CGRect, project: (Coordinate) -> CGPoint?
    ) -> [CrowdSpot] {
        var side = blockSide(cellPoints: cellPoints)
        var result: [CrowdSpot] = []
        for _ in 0..<14 {
            let inView = merge(cells, side: side).compactMap { icon -> CrowdSpot? in
                guard let point = project(icon.coordinate), visible.contains(point) else { return nil }
                return CrowdSpot(icon: icon, point: point)
            }
            let kept = separated(inView.map { ($0.point, $0.icon.level, $0.icon.weight) })
            result = kept.map { inView[$0] }
            if result.count <= maxIcons { break }
            side *= 2
        }
        return result
    }

    /// For a fixed screen (the radar): icons merged by buckets of `spacing` points, kept `spacing`
    /// apart, coarser while more than `maxIcons` remain. `points` are the cells' places on screen.
    static func icons(_ points: [(point: CGPoint, level: CrowdLevel, count: Int)]) -> [(point: CGPoint, level: CrowdLevel)] {
        var bucket = spacing
        var result: [(point: CGPoint, level: CrowdLevel)] = []
        for _ in 0..<10 {
            struct Block { var x = 0.0, y = 0.0, weight = 0.0, level = CrowdLevel.quiet }
            var blocks: [[Int]: Block] = [:]
            for item in points where item.level > .quiet {
                let key = [Int((item.point.x / bucket).rounded(.down)), Int((item.point.y / bucket).rounded(.down))]
                let weight = Double(max(1, item.count))
                var block = blocks[key] ?? Block()
                block.x += Double(item.point.x) * weight
                block.y += Double(item.point.y) * weight
                block.weight += weight
                block.level = max(block.level, item.level)
                blocks[key] = block
            }
            let merged = blocks.keys.sorted { $0.lexicographicallyPrecedes($1) }.map { key -> (point: CGPoint, level: CrowdLevel, weight: Double) in
                let block = blocks[key]!
                return (CGPoint(x: block.x / block.weight, y: block.y / block.weight), block.level, block.weight)
            }
            result = separated(merged).map { (merged[$0].point, merged[$0].level) }
            if result.count <= maxIcons { break }
            bucket *= 1.6
        }
        return result
    }

    private static func floorDiv(_ a: Int, _ b: Int) -> Int {
        let q = a / b
        return (a % b != 0 && (a < 0) != (b < 0)) ? q - 1 : q
    }
}

/// The small key to the crowd layer: the three badges with their words.
struct CrowdLegend: View {
    var body: some View {
        // One row when it fits, otherwise one level per line; the words are never cut.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) { items }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(.regularMaterial, in: Capsule())
            VStack(alignment: .leading, spacing: 3) { items }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        }
        .shadow(color: .black.opacity(0.12), radius: 3, y: 1)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Strings.crowdLegendLabel)
    }

    private var items: some View {
        ForEach(CrowdStyle.drawnLevels, id: \.self) { level in
            HStack(spacing: 4) {
                CrowdBadge(level: level, scale: 0.78)
                Text(Strings.crowdLevel(level))
                    .font(.caption2.weight(.medium))
                    .lineLimit(1)
                    .fixedSize()
            }
        }
    }
}

/// The crowd on the radar: icons at the cells' projected centres, merged when they would touch,
/// inside the radar's circle only. Drawn under the friends and the places.
struct RadarCrowdLayer: View {
    let cells: [CrowdCellState]
    let me: Coordinate
    let scale: Double
    let radius: CGFloat
    let center: CGPoint

    var body: some View {
        let points = cells.compactMap { state -> (point: CGPoint, level: CrowdLevel, count: Int)? in
            let polar = RadarGeometry.polar(from: me, to: state.cell.center)
            let placed = RadarGeometry.point(
                distance: polar.distance, bearing: polar.bearing, scale: scale, radius: radius, center: center
            )
            // Beyond the outer ring there is nothing to show: it would sit on the ring, out of place.
            return placed.isBeyond ? nil : (placed.point, state.level, state.count)
        }
        ZStack {
            ForEach(Array(CrowdClusters.icons(points).enumerated()), id: \.offset) { _, icon in
                CrowdBadge(level: icon.level)
                    .position(icon.point)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

#Preview("Legendă") {
    CrowdLegend()
        .padding()
        .background(BrandTheme.active.highlight.opacity(0.3))
}

#Preview("Insigne") {
    HStack(spacing: 12) {
        ForEach(CrowdStyle.drawnLevels, id: \.self) { CrowdBadge(level: $0) }
    }
    .padding()
    .background(Color.teal.opacity(0.3))
}
