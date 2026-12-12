import FriendFinderKit
import MapKit
import SwiftUI

/// The crowd layer's look, shared by the map, the radar, the legend and the place pins.
///
/// Three tints that differ in lightness as well as hue (yellow, orange, plum), so they stay apart
/// for the common kinds of colour blindness, at low opacity so the map stays readable. Quiet cells
/// are not drawn.
enum CrowdStyle {
    static let moderate = Color(red: 0.96, green: 0.76, blue: 0.05)
    static let busy = Color(red: 0.92, green: 0.45, blue: 0.05)
    /// Lighter on a dark screen, where the deep plum would sink into the map (white on it still
    /// reads on the place pins).
    static let packed = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.70, green: 0.33, blue: 0.72, alpha: 1)
            : UIColor(red: 0.55, green: 0.15, blue: 0.55, alpha: 1)
    })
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

/// One soft blob of the crowd layer on the map: a few concentric circles, widest and faintest
/// first, so a cell fades out at its edge instead of ending in a square. Blobs of neighbouring
/// cells overlap and merge into one cloud, and a denser cell reads stronger than a thin one.
struct CrowdBlob: Identifiable {
    let id: String
    let center: CLLocationCoordinate2D
    /// In metres.
    let radius: Double
    let level: CrowdLevel
    /// The opacity of this one ring; the rings add up to `CrowdStyle.fillOpacity` at the centre.
    let opacity: Double

    /// Reaches past the cell's corners (35 m from the centre), so neighbours merge.
    static let reachMeters = 50.0
    /// Above these many cells the blobs get fewer rings, to keep the map cheap: 5 rings up to 60
    /// cells (300 circles at most), 3 up to 120, 2 beyond (400 at 200 cells).
    static let fewerRingsAbove = 60
    static let fewestRingsAbove = 120

    /// The rings of every cell, widest first within a cell.
    /// `strength` is 1 on a light screen and more on a dark one, where a tint needs more opacity to
    /// show against the dark map.
    static func make(_ cells: [CrowdCellState], strength: Double = 1) -> [CrowdBlob] {
        let radii: [Double]
        switch cells.count {
        case ...fewerRingsAbove: radii = [1, 0.8, 0.6, 0.4, 0.2]
        case ...fewestRingsAbove: radii = [1, 0.66, 0.33]
        default: radii = [1, 0.5]
        }
        return cells.flatMap { state -> [CrowdBlob] in
            let centre = state.cell.center
            let total = min(0.7, CrowdStyle.fillOpacity(state.level) * 1.3 * strength)
            // n rings of opacity a stack to 1 - (1 - a)^n at the centre.
            let each = 1 - pow(1 - total, 1 / Double(radii.count))
            return radii.enumerated().map { index, scale in
                CrowdBlob(
                    id: "\(state.cell.id)/\(index)",
                    center: CLLocationCoordinate2D(latitude: centre.latitude, longitude: centre.longitude),
                    radius: reachMeters * scale, level: state.level, opacity: each
                )
            }
        }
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
                Circle()
                    .fill(RadialGradient(
                        colors: [CrowdStyle.color(level).opacity(0.95), CrowdStyle.color(level).opacity(0.45)],
                        center: .center, startRadius: 0, endRadius: 7
                    ))
                    .frame(width: 13, height: 13)
                Text(Strings.crowdLevel(level))
                    .font(.caption2.weight(.medium))
                    .lineLimit(1)
                    .fixedSize()
            }
        }
    }
}

/// The crowd on the radar: each cell a soft radial blob at its projected centre, as big as the
/// cell looks there (the radar's square-root distances stretch the shapes), merging with its
/// neighbours. Clipped to the radar's circle. One gradient fill per cell, so 200 cells stay cheap.
struct RadarCrowdLayer: View {
    let cells: [CrowdCellState]
    let me: Coordinate
    let scale: Double
    let radius: CGFloat
    let center: CGPoint

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let boost = colorScheme == .dark ? 1.35 : 1.0
        return Canvas { context, _ in
            for state in cells {
                func project(_ coordinate: Coordinate) -> CGPoint {
                    let polar = RadarGeometry.polar(from: me, to: coordinate)
                    return RadarGeometry.point(
                        distance: polar.distance, bearing: polar.bearing, scale: scale, radius: radius, center: center
                    ).point
                }
                let middle = project(state.cell.center)
                let reach = state.cell.corners.map { corner -> CGFloat in
                    let point = project(corner)
                    return hypot(point.x - middle.x, point.y - middle.y)
                }.max() ?? 0
                // A little past the corners so neighbours merge; never a speck, never a flood.
                let blob = min(max(reach * 1.5, 9), radius * 0.4)
                let tint = CrowdStyle.color(state.level)
                let strength = min(0.9, (CrowdStyle.fillOpacity(state.level) + 0.2) * boost)
                context.fill(
                    Path(ellipseIn: CGRect(x: middle.x - blob, y: middle.y - blob, width: blob * 2, height: blob * 2)),
                    with: .radialGradient(
                        Gradient(stops: [
                            .init(color: tint.opacity(strength), location: 0),
                            .init(color: tint.opacity(strength * 0.7), location: 0.45),
                            .init(color: tint.opacity(0), location: 1)
                        ]),
                        center: middle, startRadius: 0, endRadius: blob
                    )
                )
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
        .background(Color.teal.opacity(0.3))
}
