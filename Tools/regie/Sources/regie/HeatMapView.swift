import RegieCore
import SwiftUI

/// The crowd cells over the venue's outline. Persons per cell, never a person: a cell under ten
/// says "sub 10" (decision 42). The colour scale is fixed for the whole day, so playing it back
/// shows the crowd moving, not the scale changing.
struct HeatMapView: View {
    let dataset: AnalyticsDataset
    let day: DayData
    let counts: [Int]
    var maximum: Int

    private var used: [Bool] { day.cellsEverUsed }

    var body: some View {
        Canvas { context, size in
            let projection = Projection(dataset: dataset, size: size, used: used)
            drawVenue(&context, projection)
            drawCells(&context, projection)
            drawOutline(&context, projection)
            drawPlaces(&context, projection)
            drawCellNumbers(&context, projection)
        }
        .accessibilityElement()
        .accessibilityLabel("Harta aglomerației pe celule")
    }

    // MARK: Drawing

    private func drawVenue(_ context: inout GraphicsContext, _ projection: Projection) {
        var outline = Path()
        for (i, point) in dataset.venue.outline.enumerated() {
            let p = projection.point(point)
            i == 0 ? outline.move(to: p) : outline.addLine(to: p)
        }
        outline.closeSubpath()
        context.fill(outline, with: .color(Color.white.opacity(0.05)))
        for zone in dataset.venue.zones {
            var path = Path()
            for (i, point) in zone.polygon.enumerated() {
                let p = projection.point(point)
                i == 0 ? path.move(to: p) : path.addLine(to: p)
            }
            path.closeSubpath()
        }
    }

    /// The venue's outline, on top of the cells: about 60 percent white (as on the phone) and thick enough to read from a projector.
    private func drawOutline(_ context: inout GraphicsContext, _ projection: Projection) {
        var outline = Path()
        for (i, point) in dataset.venue.outline.enumerated() {
            let p = projection.point(point)
            i == 0 ? outline.move(to: p) : outline.addLine(to: p)
        }
        outline.closeSubpath()
        for zone in dataset.venue.zones {
            var path = Path()
            for (i, point) in zone.polygon.enumerated() {
                let p = projection.point(point)
                i == 0 ? path.move(to: p) : path.addLine(to: p)
            }
            path.closeSubpath()
            context.stroke(path, with: .color(Color.white.opacity(0.6)), style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
        }
        context.stroke(outline, with: .color(Color.white.opacity(0.6)), style: StrokeStyle(lineWidth: 3, lineJoin: .round))
    }

    private func drawCells(_ context: inout GraphicsContext, _ projection: Projection) {
        let used = used
        let side = projection.cellSide
        for (index, cell) in dataset.grid.cells.enumerated() where used[index] {
            let center = projection.point(cell.center)
            let rect = CGRect(x: center.x - side / 2 + 1, y: center.y - side / 2 + 1, width: side - 2, height: side - 2)
            let shape = Path(roundedRect: rect, cornerRadius: 5)
            let count = counts[index]
            if Privacy.isShown(count) {
                let fill = HeatColor.color(count: count, maximum: maximum)
                context.fill(shape, with: .color(fill))
                context.stroke(shape, with: .color(Color.white.opacity(0.18)), lineWidth: 1)
            } else {
                context.stroke(shape, with: .color(Color.white.opacity(0.14)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            }
        }
    }

    private func drawCellNumbers(_ context: inout GraphicsContext, _ projection: Projection) {
        let used = used
        let side = projection.cellSide
        for (index, cell) in dataset.grid.cells.enumerated() where used[index] {
            let center = projection.point(cell.center)
            let count = counts[index]
            if Privacy.isShown(count) {
                let fontSize = max(9, min(16, side * 0.28))
                let isLightText = HeatColor.labelColor(count: count, maximum: maximum) == .white
                // A dark halo under the digits, so an outline or a leader line crossing them never hides them.
                for (dx, dy) in [(-1.2, 0), (1.2, 0), (0, -1.2), (0, 1.2)] as [(CGFloat, CGFloat)] {
                    context.draw(
                        Text(Format.number(count)).font(.system(size: fontSize, weight: .bold).monospacedDigit()).foregroundColor(isLightText ? Color.black.opacity(0.75) : Color.white.opacity(0.55)),
                        at: CGPoint(x: center.x + dx, y: center.y + dy)
                    )
                }
                context.draw(
                    Text(Format.number(count)).font(.system(size: fontSize, weight: .bold).monospacedDigit()).foregroundColor(HeatColor.labelColor(count: count, maximum: maximum)),
                    at: center
                )
            } else if side > 40 {
                context.draw(
                    Text(Privacy.belowText).font(.system(size: max(8, min(12, side * 0.19)), weight: .medium)).foregroundColor(Brand.textFaint),
                    at: center
                )
            }
        }
    }

    private func drawPlaces(_ context: inout GraphicsContext, _ projection: Projection) {
        // Hall names sit in the margin beside the grid, with a short line to the hall, so they never
        // cover a cell's number.
        // The western halls go to the left margin, the others to the right, one under the other.
        let centroids = dataset.venue.zones.map { zone -> CGPoint in
            let points = zone.polygon.map(projection.point)
            return CGPoint(x: points.map(\.x).reduce(0, +) / CGFloat(points.count),
                           y: points.map(\.y).reduce(0, +) / CGFloat(points.count))
        }
        let byX = centroids.indices.sorted { centroids[$0].x < centroids[$1].x }
        let leftCount = 0  // every hall name goes to the right margin: the grid keeps the width
        var lastY: [Bool: CGFloat] = [:]
        for index in centroids.indices.sorted(by: { centroids[$0].y < centroids[$1].y }) {
            let zone = dataset.venue.zones[index]
            let centroid = centroids[index]
            let isLeft = (byX.firstIndex(of: index) ?? 0) < leftCount
            let edge = isLeft ? projection.offset.x : projection.offset.x + projection.gridWidth
            var labelY = centroid.y
            if let previous = lastY[isLeft], labelY - previous < 30 { labelY = previous + 30 }
            lastY[isLeft] = labelY
            let anchor = CGPoint(x: edge + (isLeft ? -6 : 6), y: labelY)
            var leader = Path()
            leader.move(to: centroid)
            leader.addLine(to: CGPoint(x: anchor.x, y: anchor.y))
            context.stroke(leader, with: .color(Color.white.opacity(0.4)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            context.fill(Path(ellipseIn: CGRect(x: centroid.x - 3, y: centroid.y - 3, width: 6, height: 6)), with: .color(Color.white.opacity(0.8)))
            let resolved = context.resolve(
                Text(zone.name.uppercased()).font(RegieFont.heading(12)).foregroundColor(.white)
            )
            let size = resolved.measure(in: CGSize(width: 400, height: 40))
            let width = size.width + 16
            let rect = CGRect(x: isLeft ? anchor.x - width : anchor.x, y: anchor.y - size.height / 2 - 3,
                              width: width, height: size.height + 6)
            context.fill(Path(roundedRect: rect, cornerRadius: rect.height / 2), with: .color(Brand.ink.opacity(0.85)))
            context.stroke(Path(roundedRect: rect, cornerRadius: rect.height / 2), with: .color(Brand.hairline), lineWidth: 1)
            context.draw(resolved, at: CGPoint(x: rect.midX, y: rect.midY))
        }
        // The other places are small icons in the corners of the cell they are in, so the cell's
        // number in the middle stays readable; the list beside the map names them.
        var taken: [Int: Int] = [:]
        let corners: [(CGFloat, CGFloat)] = [(0.3, -0.3), (-0.3, -0.3), (0.3, 0.3), (-0.3, 0.3)]
        for place in dataset.places where place.kind != .stage {
            let cell = projection.cell(of: place.coordinate)
            let key = cell.row * 1000 + cell.column
            let slot = taken[key, default: 0]
            taken[key] = slot + 1
            let corner = corners[slot % corners.count]
            let center = projection.cellCenter(row: cell.row, column: cell.column)
            let point = CGPoint(x: center.x + corner.0 * projection.cellSide, y: center.y + corner.1 * projection.cellSide)
            let disc = CGRect(x: point.x - 10, y: point.y - 10, width: 20, height: 20)
            context.fill(Path(ellipseIn: disc), with: .color(Brand.ink.opacity(0.92)))
            context.stroke(Path(ellipseIn: disc), with: .color(Color.white.opacity(0.6)), lineWidth: 1.5)
            var icon = context.resolve(Image.place(place.kind))
            icon.shading = .color(.white)
            context.draw(icon, in: disc.insetBy(dx: 4.5, dy: 4.5))
        }
    }

    // MARK: Geometry

    /// Metres east and north of the grid's origin, fitted into the view with the same scale both ways.
    struct Projection {
        let originLatitude: Double
        let originLongitude: Double
        let metersPerLongitude: Double
        let scale: CGFloat
        let offset: CGPoint
        let cellMeters: Double
        /// The visible window in metres east and north of the grid's origin: the cells ever used and the outline.
        let minX: Double, maxX: Double, minY: Double, maxY: Double

        init(dataset: AnalyticsDataset, size: CGSize, used: [Bool]) {
            let grid = dataset.grid
            originLatitude = grid.origin.latitude
            originLongitude = grid.origin.longitude
            metersPerLongitude = 111_320 * cos(dataset.venue.center.latitude * .pi / 180)
            cellMeters = grid.cellMeters
            var x0 = Double.infinity, x1 = -Double.infinity, y0 = Double.infinity, y1 = -Double.infinity
            for index in used.indices where used[index] {
                let cell = grid.cells[index]
                x0 = min(x0, Double(cell.column) * grid.cellMeters); x1 = max(x1, Double(cell.column + 1) * grid.cellMeters)
                y0 = min(y0, Double(cell.row) * grid.cellMeters); y1 = max(y1, Double(cell.row + 1) * grid.cellMeters)
            }
            if x0 > x1 { x0 = 0; x1 = Double(grid.columns) * grid.cellMeters; y0 = 0; y1 = Double(grid.rows) * grid.cellMeters }
            for point in dataset.venue.outline {
                let x = (point.longitude - grid.origin.longitude) * metersPerLongitude
                let y = (point.latitude - grid.origin.latitude) * 111_320
                x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, y); y1 = max(y1, y)
            }
            minX = x0; maxX = x1; minY = y0; maxY = y1
            let inset: CGFloat = 10
            let labelMargin: CGFloat = 112
            let fit = min((size.width - 2 * inset - labelMargin) / (x1 - x0), (size.height - 2 * inset) / (y1 - y0))
            scale = fit
            offset = CGPoint(x: inset + (size.width - 2 * inset - labelMargin - (x1 - x0) * fit) / 2, y: (size.height - (y1 - y0) * fit) / 2)
        }

        var cellSide: CGFloat { cellMeters * scale }
        var gridWidth: CGFloat { (maxX - minX) * scale }

        func cell(of coordinate: LatLon) -> (row: Int, column: Int) {
            let x = (coordinate.longitude - originLongitude) * metersPerLongitude
            let y = (coordinate.latitude - originLatitude) * 111_320
            return (Int((y / cellMeters).rounded(.down)), Int((x / cellMeters).rounded(.down)))
        }

        func cellCenter(row: Int, column: Int) -> CGPoint {
            CGPoint(x: offset.x + ((Double(column) + 0.5) * cellMeters - minX) * scale,
                    y: offset.y + (maxY - (Double(row) + 0.5) * cellMeters) * scale)
        }

        func point(_ coordinate: LatLon) -> CGPoint {
            let x = (coordinate.longitude - originLongitude) * metersPerLongitude
            let y = (coordinate.latitude - originLatitude) * 111_320
            // North is up: the view's y grows downwards.
            return CGPoint(x: offset.x + (x - minX) * scale, y: offset.y + (maxY - y) * scale)
        }
    }
}

/// A sequential scale in lightness: from near-black grey through greys to a light grey, and only
/// the densest step is tinted to the festival pink (#FFA0D1). The lightness only ever rises
/// (checked at a hundred points of the ramp), so density reads without colour vision, on a
/// print-out in grey, and for a colour-blind viewer. Pink, not the festival's yellow, for "hot":
/// it is the one accent already used for the main action, so the Regie keeps one accent; yellow
/// would also sit next to the amber of the warnings.
enum HeatColor {
    private static let stops: [(Double, (Double, Double, Double))] = [
        (0.0, (0x26 / 255, 0x26 / 255, 0x26 / 255)),
        (0.35, (0x55 / 255, 0x55 / 255, 0x55 / 255)),
        (0.70, (0x9A / 255, 0x9A / 255, 0x9A / 255)),
        (0.86, (0xB0 / 255, 0xB0 / 255, 0xB0 / 255)),
        (1.0, (0xFF / 255, 0xA0 / 255, 0xD1 / 255)),
    ]

    private static func eased(count: Int, maximum: Int) -> Double {
        let span = Double(max(maximum - Privacy.minimumShown, 1))
        let t = min(max(Double(count - Privacy.minimumShown) / span, 0), 1)
        return pow(t, 0.75)
    }

    private static func rgb(_ eased: Double) -> (Double, Double, Double) {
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

    /// The number written on a cell: white on the dark half, black on the light half, whichever
    /// reads better on that cell's own colour (4.64:1 at the worst point of the ramp, about
    /// the middle grey; 15:1 at the dark end, 11.2:1 on the pink).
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
