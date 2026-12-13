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
            let projection = Projection(dataset: dataset, size: size)
            drawVenue(&context, projection)
            drawCells(&context, projection)
            drawPlaces(&context, projection)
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
            context.stroke(path, with: .color(Brand.accentSoft.opacity(0.35)), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
        }
        context.stroke(outline, with: .color(Brand.accentSoft.opacity(0.85)), style: StrokeStyle(lineWidth: 2, lineJoin: .round))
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
                context.fill(shape, with: .color(fill.opacity(0.82)))
                context.stroke(shape, with: .color(Color.white.opacity(0.18)), lineWidth: 1)
                context.draw(
                    Text(Format.number(count)).font(.system(size: max(9, min(14, side * 0.26)), weight: .bold).monospacedDigit()).foregroundColor(.white),
                    at: center
                )
            } else {
                context.stroke(shape, with: .color(Color.white.opacity(0.14)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                if side > 40 {
                    context.draw(
                        Text(Privacy.belowText).font(.system(size: max(8, min(11, side * 0.19)), weight: .medium)).foregroundColor(Color.white.opacity(0.4)),
                        at: center
                    )
                }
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
        let leftCount = (centroids.count + 1) / 2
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
            context.stroke(leader, with: .color(Brand.accentSoft.opacity(0.6)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            context.fill(Path(ellipseIn: CGRect(x: centroid.x - 3, y: centroid.y - 3, width: 6, height: 6)), with: .color(Brand.accentSoft))
            let resolved = context.resolve(
                Text(zone.name.uppercased()).font(.system(size: 11, weight: .heavy)).foregroundColor(.white)
            )
            let size = resolved.measure(in: CGSize(width: 400, height: 40))
            let width = size.width + 16
            let rect = CGRect(x: isLeft ? anchor.x - width : anchor.x, y: anchor.y - size.height / 2 - 3,
                              width: width, height: size.height + 6)
            context.fill(Path(roundedRect: rect, cornerRadius: rect.height / 2), with: .color(Brand.ink.opacity(0.85)))
            context.stroke(Path(roundedRect: rect, cornerRadius: rect.height / 2), with: .color(Brand.accentSoft.opacity(0.6)), lineWidth: 1)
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
            context.stroke(Path(ellipseIn: disc), with: .color(Brand.accentSoft), lineWidth: 1.5)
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
        let heightMeters: Double
        let columns: Int
        let cellMeters: Double

        init(dataset: AnalyticsDataset, size: CGSize) {
            let grid = dataset.grid
            originLatitude = grid.origin.latitude
            originLongitude = grid.origin.longitude
            metersPerLongitude = 111_320 * cos(dataset.venue.center.latitude * .pi / 180)
            cellMeters = grid.cellMeters
            let widthMeters = Double(grid.columns) * grid.cellMeters
            heightMeters = Double(grid.rows) * grid.cellMeters
            columns = grid.columns
            let inset: CGFloat = 12
            let fit = min((size.width - 2 * inset - 2 * 92) / widthMeters, (size.height - 2 * inset) / heightMeters)
            scale = fit
            offset = CGPoint(x: (size.width - widthMeters * fit) / 2, y: (size.height - heightMeters * fit) / 2)
        }

        var cellSide: CGFloat { cellMeters * scale }
        var gridWidth: CGFloat { CGFloat(columns) * cellMeters * scale }

        func cell(of coordinate: LatLon) -> (row: Int, column: Int) {
            let x = (coordinate.longitude - originLongitude) * metersPerLongitude
            let y = (coordinate.latitude - originLatitude) * 111_320
            return (Int((y / cellMeters).rounded(.down)), Int((x / cellMeters).rounded(.down)))
        }

        func cellCenter(row: Int, column: Int) -> CGPoint {
            CGPoint(x: offset.x + (Double(column) + 0.5) * cellMeters * scale,
                    y: offset.y + (heightMeters - (Double(row) + 0.5) * cellMeters) * scale)
        }

        func point(_ coordinate: LatLon) -> CGPoint {
            let x = (coordinate.longitude - originLongitude) * metersPerLongitude
            let y = (coordinate.latitude - originLatitude) * 111_320
            // North is up: the view's y grows downwards.
            return CGPoint(x: offset.x + x * scale, y: offset.y + (heightMeters - y) * scale)
        }
    }
}

/// A sequential scale from the quiet blue of the logo through amber to a hot coral.
enum HeatColor {
    private static let stops: [(Double, (Double, Double, Double))] = [
        (0.0, (0.10, 0.27, 0.80)),
        (0.35, (0.36, 0.52, 0.93)),
        (0.68, (1.00, 0.72, 0.30)),
        (1.0, (1.00, 0.33, 0.40)),
    ]

    static func color(count: Int, maximum: Int) -> Color {
        let span = Double(max(maximum - Privacy.minimumShown, 1))
        let t = min(max(Double(count - Privacy.minimumShown) / span, 0), 1)
        let eased = pow(t, 0.75)
        for i in 1..<stops.count where eased <= stops[i].0 {
            let (t0, a) = stops[i - 1]
            let (t1, b) = stops[i]
            let u = (eased - t0) / (t1 - t0)
            return Color(red: a.0 + (b.0 - a.0) * u, green: a.1 + (b.1 - a.1) * u, blue: a.2 + (b.2 - a.2) * u)
        }
        let last = stops[stops.count - 1].1
        return Color(red: last.0, green: last.1, blue: last.2)
    }

    static var gradient: LinearGradient {
        LinearGradient(colors: stride(from: 0.0, through: 1.0, by: 0.1).map { t in
            color(count: Privacy.minimumShown + Int(t * 1000), maximum: Privacy.minimumShown + 1000)
        }, startPoint: .leading, endPoint: .trailing)
    }
}
