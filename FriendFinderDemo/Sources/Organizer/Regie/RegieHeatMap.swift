import SwiftUI

/// The crowd cells over the venue's outline, as on the desktop Regie (`HeatMapView`): persons per
/// cell, never a person; a cell under ten says "sub 10" (decision 42). The colour scale is fixed
/// for the whole day, so playing it back shows the crowd moving and not the scale changing.
///
/// What the phone does differently: the grid takes the whole card width, the venue outline is a
/// solid 2.5 pt white line (the desktop's was faint) and the halls are numbered discs on their
/// own outline with the names written large under the map, because a name in a margin does not
/// fit at 375 pt.
struct RegieHeatMap: View {
    let dataset: AnalyticsDataset
    let day: DayData
    let counts: [Int]
    let maximum: Int

    private var used: [Bool] { day.cellsEverUsed }

    /// The map is as tall as it is wide times the grid's own proportion.
    static func height(for width: CGFloat, dataset: AnalyticsDataset) -> CGFloat {
        width * CGFloat(dataset.grid.rows) / CGFloat(max(dataset.grid.columns, 1))
    }

    var body: some View {
        Canvas { context, size in
            let projection = RegieProjection(dataset: dataset, size: size)
            drawVenue(&context, projection)
            drawCells(&context, projection)
            drawHallMarks(&context, projection)
            // The counts come last, with a dark halo, so no outline or disc lies over a digit.
            drawCounts(&context, projection)
        }
        .aspectRatio(CGFloat(dataset.grid.columns) / CGFloat(max(dataset.grid.rows, 1)), contentMode: .fit)
        .accessibilityElement()
        .accessibilityLabel("Harta aglomerației pe celule")
    }

    private func path(_ points: [LatLon], _ projection: RegieProjection) -> Path {
        var path = Path()
        for (i, point) in points.enumerated() {
            let p = projection.point(point)
            i == 0 ? path.move(to: p) : path.addLine(to: p)
        }
        path.closeSubpath()
        return path
    }

    /// The cell fills, under the outline.
    private func drawCells(_ context: inout GraphicsContext, _ projection: RegieProjection) {
        let used = used
        let side = projection.cellSide
        for (index, cell) in dataset.grid.cells.enumerated() where used[index] {
            let center = projection.point(cell.center)
            let rect = CGRect(x: center.x - side / 2 + 1, y: center.y - side / 2 + 1, width: side - 2, height: side - 2)
            let shape = Path(roundedRect: rect, cornerRadius: 4)
            let count = counts[index]
            if Privacy.isShown(count) {
                context.fill(shape, with: .color(RegieHeatColor.color(count: count, maximum: maximum)))
            } else {
                context.stroke(shape, with: .color(Color.white.opacity(0.22)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            }
        }
    }

    /// The counts and "sub 10", drawn last so no outline line runs through a digit.
    private func drawCounts(_ context: inout GraphicsContext, _ projection: RegieProjection) {
        let used = used
        let side = projection.cellSide
        for (index, cell) in dataset.grid.cells.enumerated() where used[index] {
            let center = projection.point(cell.center)
            let count = counts[index]
            if Privacy.isShown(count) {
                let size = max(9, min(13, side * 0.3))
                for d in [CGPoint(x: -1, y: 0), CGPoint(x: 1, y: 0), CGPoint(x: 0, y: -1), CGPoint(x: 0, y: 1)] {
                    context.draw(
                        Text(Format.number(count)).font(.system(size: size, weight: .bold).monospacedDigit())
                            .foregroundColor(RegieHeatColor.labelColor(count: count, maximum: maximum) == .white ? Color.black.opacity(0.55) : Color.white.opacity(0.45)),
                        at: CGPoint(x: center.x + d.x, y: center.y + d.y)
                    )
                }
                context.draw(
                    Text(Format.number(count))
                        .font(.system(size: max(9, min(13, side * 0.3)), weight: .bold).monospacedDigit())
                        .foregroundColor(RegieHeatColor.labelColor(count: count, maximum: maximum)),
                    at: center
                )
            } else {
                context.draw(
                    Text(Privacy.belowText).font(.system(size: max(8, min(10, side * 0.22)), weight: .medium))
                        .foregroundColor(ShellPalette.onHeroSecondary),
                    at: center
                )
            }
        }
    }

    /// The outline and the halls are drawn OVER the cells, so they are never hidden by a colour.
    private func drawVenue(_ context: inout GraphicsContext, _ projection: RegieProjection) {
        context.fill(path(dataset.venue.outline, projection), with: .color(Color.white.opacity(0.05)))
    }

    /// The centres of the cells that show a number, which the discs keep away from.
    private func shownCenters(_ projection: RegieProjection) -> [CGPoint] {
        let used = used
        return dataset.grid.cells.enumerated().compactMap { index, cell in
            used[index] && Privacy.isShown(counts[index]) ? projection.point(cell.center) : nil
        }
    }

    private func drawHallMarks(_ context: inout GraphicsContext, _ projection: RegieProjection) {
        for zone in dataset.venue.zones {
            context.stroke(path(zone.polygon, projection), with: .color(Color.white.opacity(0.4)),
                           style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
        }
        context.stroke(path(dataset.venue.outline, projection), with: .color(Color.white.opacity(0.6)),
                       style: StrokeStyle(lineWidth: 2.5, lineJoin: .round))
        for (index, zone) in dataset.venue.zones.enumerated() {
            let corner = RegieHallMark.anchor(of: zone, projection, avoiding: shownCenters(projection))
            let disc = CGRect(x: corner.x - 9, y: corner.y - 9, width: 18, height: 18)
            context.fill(Path(ellipseIn: disc), with: .color(.white))
            context.draw(
                Text("\(index + 1)").font(.system(size: 11, weight: .heavy)).foregroundColor(.black),
                at: corner
            )
        }
    }
}

enum RegieHallMark {
    /// The corner of the hall's outline nearest the edge of the map, where the cells hold the
    /// least, nudged inside the map so the disc is not cut.
    static func anchor(of zone: VenueZone, _ projection: RegieProjection, avoiding centers: [CGPoint] = []) -> CGPoint {
        let size = projection.size
        func clamped(_ p: CGPoint) -> CGPoint {
            CGPoint(x: min(max(p.x, 11), size.width - 11), y: min(max(p.y, 11), size.height - 11))
        }
        // The corner farthest from every number; on a tie the one nearest the edge.
        func clearance(_ p: CGPoint) -> CGFloat {
            centers.map { hypot($0.x - p.x, $0.y - p.y) }.min() ?? .greatestFiniteMagnitude
        }
        func edgeDistance(_ p: CGPoint) -> CGFloat { min(p.x, size.width - p.x, p.y, size.height - p.y) }
        let corners = zone.polygon.map { clamped(projection.point($0)) }
        return corners.max { a, b in
            let ca = min(clearance(a), 40), cb = min(clearance(b), 40)
            return ca != cb ? ca < cb : edgeDistance(a) > edgeDistance(b)
        } ?? .zero
    }
}

/// The names of the halls under the map, each with its numbered disc.
struct RegieHallLegend: View {
    let dataset: AnalyticsDataset

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(dataset.venue.zones.enumerated()), id: \.element.id) { index, zone in
                HStack(spacing: 10) {
                    Text("\(index + 1)")
                        .font(.system(size: 13, weight: .heavy))
                        .foregroundStyle(.black)
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(.white))
                    Text(zone.name).ffHeading(14, uppercase: true).foregroundStyle(.white)
                    Spacer(minLength: 0)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}

/// The scale and the "sub 10" key under the map.
struct RegieHeatLegend: View {
    let maximum: Int

    var body: some View {
        HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 4)
                .strokeBorder(Color.white.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                .frame(width: 20, height: 14)
            Text(AnalyticsStrings.belowTen).font(.footnote).foregroundStyle(ShellPalette.onHeroSecondary)
            Spacer(minLength: 6)
            RegieHeatColor.gradient.frame(height: 10).clipShape(Capsule()).frame(minWidth: 40, maxWidth: .infinity)
            Text("10 – \(Format.number(maximum))").font(.footnote.monospacedDigit()).foregroundStyle(ShellPalette.onHeroSecondary)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Metres east and north of the grid's origin, fitted into the view with the same scale both ways.
struct RegieProjection {
    let size: CGSize
    private let originLatitude: Double
    private let originLongitude: Double
    private let metersPerLongitude: Double
    private let scale: CGFloat
    private let offset: CGPoint
    private let heightMeters: Double
    let cellSide: CGFloat

    init(dataset: AnalyticsDataset, size: CGSize) {
        let grid = dataset.grid
        self.size = size
        originLatitude = grid.origin.latitude
        originLongitude = grid.origin.longitude
        metersPerLongitude = 111_320 * cos(dataset.venue.center.latitude * .pi / 180)
        let widthMeters = Double(grid.columns) * grid.cellMeters
        heightMeters = Double(grid.rows) * grid.cellMeters
        let fit = min(size.width / widthMeters, size.height / heightMeters)
        scale = fit
        offset = CGPoint(x: (size.width - widthMeters * fit) / 2, y: (size.height - heightMeters * fit) / 2)
        cellSide = grid.cellMeters * fit
    }

    func point(_ coordinate: LatLon) -> CGPoint {
        let x = (coordinate.longitude - originLongitude) * metersPerLongitude
        let y = (coordinate.latitude - originLatitude) * 111_320
        // North is up: the view's y grows downwards.
        return CGPoint(x: offset.x + x * scale, y: offset.y + (heightMeters - y) * scale)
    }
}

/// The desktop's sequential scale in lightness (`HeatColor`): near-black grey through greys to a
/// light grey, and only the densest step is the fixed pink. Lightness only rises, so
/// density reads without colour vision. Nothing here follows the theme.
enum RegieHeatColor {
    /// Fixed (#FFA0D1), so the peak step means the same in every theme.
    private static let accent: (Double, Double, Double) = (1.0, 160 / 255, 209 / 255)

    private static var stops: [(Double, (Double, Double, Double))] {
        [
            (0.0, (0x26 / 255, 0x26 / 255, 0x26 / 255)),
            (0.35, (0x55 / 255, 0x55 / 255, 0x55 / 255)),
            (0.70, (0x9A / 255, 0x9A / 255, 0x9A / 255)),
            (0.86, (0xB0 / 255, 0xB0 / 255, 0xB0 / 255)),
            (1.0, accent),
        ]
    }

    private static func eased(count: Int, maximum: Int) -> Double {
        let span = Double(max(maximum - Privacy.minimumShown, 1))
        let t = min(max(Double(count - Privacy.minimumShown) / span, 0), 1)
        return pow(t, 0.75)
    }

    private static func rgb(_ eased: Double) -> (Double, Double, Double) {
        let stops = stops
        for i in 1..<stops.count where eased <= stops[i].0 {
            let (t0, a) = stops[i - 1]
            let (t1, b) = stops[i]
            let u = (eased - t0) / (t1 - t0)
            return (a.0 + (b.0 - a.0) * u, a.1 + (b.1 - a.1) * u, a.2 + (b.2 - a.2) * u)
        }
        return stops[stops.count - 1].1
    }

    static func color(count: Int, maximum: Int) -> Color {
        let c = rgb(eased(count: count, maximum: maximum))
        return Color(red: c.0, green: c.1, blue: c.2)
    }

    /// The number written on a cell: white on the dark half, black on the light half.
    static func labelColor(count: Int, maximum: Int) -> Color {
        func linear(_ v: Double) -> Double { v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        let c = rgb(eased(count: count, maximum: maximum))
        let luminance = 0.2126 * linear(c.0) + 0.7152 * linear(c.1) + 0.0722 * linear(c.2)
        let whiteContrast = 1.05 / (luminance + 0.05)
        let blackContrast = (luminance + 0.05) / 0.05
        return whiteContrast >= blackContrast ? .white : .black
    }

    static var gradient: LinearGradient {
        LinearGradient(colors: stride(from: 0.0, through: 1.0, by: 0.1).map { t in
            color(count: Privacy.minimumShown + Int(t * 1000), maximum: Privacy.minimumShown + 1000)
        }, startPoint: .leading, endPoint: .trailing)
    }
}
