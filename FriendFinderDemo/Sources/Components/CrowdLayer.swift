import FriendFinderKit
import SwiftUI

/// The crowd layer's look, shared by the map, the radar, the legend and the place pins.
///
/// Three tints that differ in lightness as well as hue (yellow, orange, plum), so they stay apart
/// for the common kinds of colour blindness, at low opacity so the map stays readable. Quiet cells
/// are not drawn.
enum CrowdStyle {
    static let moderate = Color(red: 0.96, green: 0.76, blue: 0.05)
    static let busy = Color(red: 0.92, green: 0.45, blue: 0.05)
    static let packed = Color(red: 0.55, green: 0.15, blue: 0.55)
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

    /// How strongly a cell is filled; quiet cells are not drawn at all.
    static func fillOpacity(_ level: CrowdLevel) -> Double {
        switch level {
        case .quiet: 0
        case .moderate: 0.3
        case .busy: 0.36
        case .packed: 0.42
        }
    }

    /// The levels the layer draws, lowest first.
    static let drawnLevels: [CrowdLevel] = [.moderate, .busy, .packed]

    /// The cells worth drawing: every one above quiet.
    static func drawnCells(_ snapshot: CrowdSnapshot) -> [CrowdCellState] {
        snapshot.cells.filter { $0.level > .quiet }
    }
}

/// The small key to the crowd layer: three swatches with their words.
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
                RoundedRectangle(cornerRadius: 3)
                    .fill(CrowdStyle.color(level).opacity(0.75))
                    .frame(width: 12, height: 12)
                Text(Strings.crowdLevel(level))
                    .font(.caption2.weight(.medium))
                    .lineLimit(1)
                    .fixedSize()
            }
        }
    }
}

/// The crowd cells on the radar: each cell's four corners projected like a friend, so the shapes
/// follow the radar's square-root distances. Clipped to the radar's circle.
struct RadarCrowdLayer: View {
    let cells: [CrowdCellState]
    let me: Coordinate
    let scale: Double
    let radius: CGFloat
    let center: CGPoint

    var body: some View {
        Canvas { context, _ in
            for state in cells {
                let corners = state.cell.corners.map { corner -> CGPoint in
                    let polar = RadarGeometry.polar(from: me, to: corner)
                    return RadarGeometry.point(
                        distance: polar.distance, bearing: polar.bearing, scale: scale, radius: radius, center: center
                    ).point
                }
                guard let first = corners.first else { continue }
                var path = Path()
                path.move(to: first)
                for corner in corners.dropFirst() { path.addLine(to: corner) }
                path.closeSubpath()
                context.fill(path, with: .color(CrowdStyle.color(state.level).opacity(CrowdStyle.fillOpacity(state.level) + 0.08)))
            }
        }
        .mask {
            Circle()
                .frame(width: radius * 2, height: radius * 2)
                .position(center)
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
