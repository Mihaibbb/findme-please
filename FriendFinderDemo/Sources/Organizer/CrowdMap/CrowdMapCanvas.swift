import SwiftUI

/// Where the layout sits on the screen: a fit, a zoom and a pan. Plain values, so a layer can
/// compare two of them and skip a redraw.
struct CrowdViewport: Equatable {
    var size: CGSize
    var bounds: CGRect
    var zoom: CGFloat = 1
    var pan: CGSize = .zero

    var baseScale: CGFloat {
        max(0.01, min((size.width - 12) / bounds.width, (size.height - 12) / bounds.height))
    }
    var scale: CGFloat { baseScale * zoom }

    func screen(_ x: Float, _ y: Float) -> CGPoint {
        CGPoint(x: size.width / 2 + pan.width + (CGFloat(x) - bounds.midX) * scale,
                y: size.height / 2 + pan.height + (CGFloat(y) - bounds.midY) * scale)
    }
    func screen(_ p: CrowdPoint) -> CGPoint { screen(p.x, p.y) }

    func world(_ p: CGPoint) -> CrowdPoint {
        CrowdPoint(Float((p.x - size.width / 2 - pan.width) / scale + bounds.midX),
                   Float((p.y - size.height / 2 - pan.height) / scale + bounds.midY))
    }
}

/// The colours of the map: a dark ground in the family of the reference image.
enum CrowdPalette {
    static let background = Color(red: 0.045, green: 0.075, blue: 0.066)
    static let ground = Color(red: 0.075, green: 0.115, blue: 0.105)
    static let beach = Color(red: 0.145, green: 0.130, blue: 0.105)
    static let seaTop = Color(red: 0.050, green: 0.115, blue: 0.200)
    static let seaBottom = Color(red: 0.040, green: 0.080, blue: 0.150)
    static let path = Color(red: 0.62, green: 0.72, blue: 0.66)
    static let bar = Color(red: 0.94, green: 0.89, blue: 0.80)
    // Crowd density, few to many.
    static let heat: [Color] = [
        Color(red: 0.36, green: 0.55, blue: 0.94),
        Color(red: 0.24, green: 0.78, blue: 0.76),
        Color(red: 0.96, green: 0.77, blue: 0.26),
        Color(red: 0.96, green: 0.52, blue: 0.24),
        Color(red: 0.94, green: 0.30, blue: 0.42),
    ]
    // The search.
    static let phone = Color(red: 0.55, green: 0.60, blue: 0.66)
    static let received = Color(red: 0.31, green: 0.54, blue: 0.93)
    static let saw = Color(red: 0.90, green: 0.63, blue: 0.20)
    static let signal = Color(red: 0.22, green: 0.76, blue: 0.58)
    static let you = Color.white
    static let friend = Color(red: 0.85, green: 0.30, blue: 0.55)
}

/// What the dots layer shows.
enum CrowdLayerMode: Equatable {
    case crowd
    case mesh
}

/// A zone drawn with a glow and its number.
struct CrowdHotspot: Equatable {
    let zone: Int
    let count: Int
}

// MARK: Backdrop

/// The ground: sea, beach, paths, halls and stage bars. Redrawn only when the viewport changes.
struct CrowdBackdropLayer: View, Equatable {
    let layout: CrowdLayout
    let viewport: CrowdViewport

    nonisolated static func == (a: Self, b: Self) -> Bool { a.layout.id == b.layout.id && a.viewport == b.viewport }

    var body: some View {
        Canvas { context, _ in
            let vp = viewport
            func path(_ points: [CrowdPoint]) -> Path {
                var p = Path()
                for (i, point) in points.enumerated() {
                    let s = vp.screen(point)
                    if i == 0 { p.move(to: s) } else { p.addLine(to: s) }
                }
                p.closeSubpath()
                return p
            }
            if !layout.sea.isEmpty {
                let seaPath = path(layout.sea)
                context.fill(seaPath, with: .linearGradient(
                    Gradient(colors: [CrowdPalette.seaTop, CrowdPalette.seaBottom]),
                    startPoint: vp.screen(layout.sea[0]), endPoint: vp.screen(layout.sea[2])))
                // A few waves.
                let top = layout.sea[0], bottom = layout.sea[2]
                var y = top.y + 30
                while y < bottom.y - 10 {
                    var wave = Path()
                    var x = top.x + 8
                    wave.move(to: vp.screen(x, y))
                    while x < bottom.x - 8 {
                        x += 6
                        wave.addLine(to: vp.screen(x, y + 2.2 * sin((x - top.x) / 3.5)))
                    }
                    context.stroke(wave, with: .color(.white.opacity(0.07)), lineWidth: 1)
                    y += 34
                }
            }
            if !layout.beach.isEmpty { context.fill(path(layout.beach), with: .color(CrowdPalette.beach)) }
            let ground = path(layout.ground)
            context.fill(ground, with: .color(CrowdPalette.ground))
            context.stroke(ground, with: .color(.white.opacity(0.14)), lineWidth: 1)
            for hall in layout.halls where hall.count >= 3 {
                let p = path(hall)
                context.fill(p, with: .color(.white.opacity(0.07)))
                context.stroke(p, with: .color(.white.opacity(0.45)), lineWidth: 1.3)
            }
            for line in layout.paths where line.count >= 2 {
                var p = Path()
                for (i, point) in line.enumerated() {
                    let s = vp.screen(point)
                    if i == 0 { p.move(to: s) } else { p.addLine(to: s) }
                }
                context.stroke(p, with: .color(CrowdPalette.path.opacity(0.10)),
                               style: StrokeStyle(lineWidth: max(6, 22 * vp.scale), lineCap: .round, lineJoin: .round))
            }
            for bar in layout.bars {
                let a = vp.screen(Float(bar.rect.minX), Float(bar.rect.minY))
                let b = vp.screen(Float(bar.rect.maxX), Float(bar.rect.maxY))
                let r = CGRect(x: a.x, y: a.y, width: b.x - a.x, height: max(4, b.y - a.y))
                context.fill(Path(roundedRect: r, cornerRadius: 2), with: .color(CrowdPalette.bar))
            }
        }
        .allowsHitTesting(false)
    }
}

// MARK: Dots

/// The dots, in one Canvas pass. Crowd mode draws the first n dots of each cell's seeded pool,
/// n from the count; mesh mode draws the simulated phones. Every dot is DRAWN from a count: it is
/// not a person and not a position (see `CrowdField`). Redrawn when the minute, the mode, the
/// search or the viewport changes, never while a gesture only moves the finished picture.
struct CrowdDotsLayer: View, Equatable {
    let field: CrowdField
    let mode: CrowdLayerMode
    let minute: Int
    let hotspots: [CrowdHotspot]
    let mesh: MeshResult?
    let meshRevision: Int
    /// Seconds of the search that have played; negative before the search.
    let reveal: Float
    let viewport: CrowdViewport

    nonisolated static func == (a: Self, b: Self) -> Bool {
        a.field === b.field && a.mode == b.mode && a.minute == b.minute && a.hotspots == b.hotspots
            && a.meshRevision == b.meshRevision && a.reveal == b.reveal && a.viewport == b.viewport
    }

    var body: some View {
        Canvas { context, size in
            let vp = viewport
            let side = max(1.5, min(5, 2.3 * pow(vp.zoom, 0.55) * max(0.8, min(1.6, vp.baseScale * 2))))
            let half = side / 2
            let visible = CGRect(origin: .zero, size: size).insetBy(dx: -6, dy: -6)
            switch mode {
            case .crowd:
                drawGlow(context, vp)
                var paths = [Path](repeating: Path(), count: CrowdPalette.heat.count)
                let n = field.cells.count
                let value = field.dotValue
                let scale = Float(field.heatScale)
                for i in 0..<n {
                    let count = field.count(minute: minute, cell: i)
                    guard count >= CrowdField.reportingThreshold else { continue }
                    let start = Int(field.poolStart[i]), pool = Int(field.poolStart[i + 1]) - start
                    let dots = min(pool, (Int(count) + value / 2) / value)
                    if dots == 0 { continue }
                    for k in start..<(start + dots) {
                        let p = vp.screen(field.poolX[k], field.poolY[k])
                        guard visible.contains(p) else { continue }
                        let local = field.smoothCount(minute: minute, x: field.poolX[k], y: field.poolY[k])
                        let t = (max(local, 0) / scale).squareRoot()
                        let bucket = min(paths.count - 1, Int(t * Float(paths.count) * 0.95))
                        paths[bucket].addRect(CGRect(x: p.x - half, y: p.y - half, width: side, height: side))
                    }
                }
                for (i, p) in paths.enumerated() { context.fill(p, with: .color(CrowdPalette.heat[i])) }
            case .mesh:
                guard let mesh else { return }
                var grey = Path(), blue = Path(), orange = Path(), green = Path()
                for i in 0..<mesh.x.count {
                    let p = vp.screen(mesh.x[i], mesh.y[i])
                    guard visible.contains(p) else { continue }
                    let r = CGRect(x: p.x - half, y: p.y - half, width: side, height: side)
                    if mesh.kind[i] == 1 { orange.addRect(r) }
                    else if mesh.kind[i] == 2 { green.addRect(r) }
                    else if mesh.hop[i] >= 0, mesh.arrival[i] <= reveal { blue.addRect(r) }
                    else { grey.addRect(r) }
                }
                context.fill(grey, with: .color(CrowdPalette.phone.opacity(0.85)))
                context.fill(blue, with: .color(CrowdPalette.received))
                context.fill(green, with: .color(CrowdPalette.signal))
                context.fill(orange, with: .color(CrowdPalette.saw))
            }
        }
        .allowsHitTesting(false)
    }

    /// A soft glow under each hotspot, from the zone's shape.
    private func drawGlow(_ context: GraphicsContext, _ vp: CrowdViewport) {
        for spot in hotspots {
            let zone = field.layout.zones[spot.zone]
            let b = zone.shape.bounds
            let c = vp.screen(zone.shape.centre)
            let radius = CGFloat(max(b.max.x - b.min.x, b.max.y - b.min.y)) * vp.scale * 0.62
            let rect = CGRect(x: c.x - radius, y: c.y - radius, width: radius * 2, height: radius * 2)
            context.fill(Path(ellipseIn: rect), with: .radialGradient(
                Gradient(colors: [Color(red: 0.96, green: 0.52, blue: 0.30).opacity(0.38), .clear]),
                center: c, startRadius: 0, endRadius: radius))
        }
    }
}

// MARK: Overlay

/// Labels, hotspot numbers, markers and the path of the search. Cheap, redrawn on any change.
struct CrowdOverlayLayer: View, Equatable {
    let field: CrowdField
    let mode: CrowdLayerMode
    let minute: Int
    let hotspots: [CrowdHotspot]
    let zoneCounts: [Int]
    let selectedZone: Int?
    let mesh: MeshResult?
    let reveal: Float
    let you: CrowdPoint
    let friend: CrowdPoint
    let rangeMetres: Double
    let viewport: CrowdViewport

    nonisolated static func == (a: Self, b: Self) -> Bool {
        a.field === b.field && a.mode == b.mode && a.minute == b.minute && a.hotspots == b.hotspots
            && a.selectedZone == b.selectedZone && a.reveal == b.reveal && a.you == b.you && a.friend == b.friend
            && a.rangeMetres == b.rangeMetres && a.viewport == b.viewport && a.meshID == b.meshID
    }

    nonisolated private var meshID: Int { mesh.map { $0.x.count &* 31 &+ $0.reachedCount } ?? -1 }

    var body: some View {
        Canvas { context, _ in
            let vp = viewport
            let layout = field.layout
            let fontSize = min(15, 12 + (vp.zoom - 1) * 0.8)

            // Labels keep clear of each other: one that would overlap a placed label moves down or up.
            var placed: [CGRect] = []
            func label(_ text: String, at start: CGPoint, size: CGFloat = fontSize, weight: Font.Weight = .semibold,
                       color: Color = .white, pill: Bool = false) {
                let resolved = context.resolve(Text(text).font(.system(size: size, weight: weight, design: .rounded)).foregroundStyle(color))
                let s = resolved.measure(in: CGSize(width: 400, height: 40))
                let pad: CGFloat = pill ? 7 : 2
                var point = start
                for step in [0, 1, -1, 2, -2, 3] as [CGFloat] {
                    let candidate = CGPoint(x: start.x, y: start.y + step * (s.height + 6))
                    let box = CGRect(x: candidate.x - s.width / 2 - pad, y: candidate.y - s.height / 2 - 3, width: s.width + 2 * pad, height: s.height + 6)
                    point = candidate
                    if !placed.contains(where: { $0.intersects(box) }) { break }
                }
                placed.append(CGRect(x: point.x - s.width / 2 - pad, y: point.y - s.height / 2 - 3, width: s.width + 2 * pad, height: s.height + 6))
                if pill {
                    let r = CGRect(x: point.x - s.width / 2 - 7, y: point.y - s.height / 2 - 3, width: s.width + 14, height: s.height + 6)
                    context.fill(Path(roundedRect: r, cornerRadius: r.height / 2), with: .color(.black.opacity(0.62)))
                    context.stroke(Path(roundedRect: r, cornerRadius: r.height / 2), with: .color(.white.opacity(0.18)), lineWidth: 1)
                    context.draw(resolved, at: point, anchor: .center)
                } else {
                    context.drawLayer { layer in
                        layer.addFilter(.shadow(color: .black.opacity(0.9), radius: 2.5, x: 0, y: 0))
                        layer.draw(resolved, at: point, anchor: .center)
                    }
                }
            }

            if let selected = selectedZone {
                let zone = layout.zones[selected]
                let b = zone.shape.bounds
                let a = vp.screen(b.min), c = vp.screen(b.max)
                let rect = CGRect(x: a.x, y: a.y, width: c.x - a.x, height: c.y - a.y)
                let outline: Path
                if case let .polygon(points) = zone.shape {
                    var p = Path()
                    for (i, q) in points.enumerated() { if i == 0 { p.move(to: vp.screen(q)) } else { p.addLine(to: vp.screen(q)) } }
                    p.closeSubpath()
                    outline = p
                } else { outline = Path(ellipseIn: rect) }
                context.stroke(outline, with: .color(.white.opacity(0.9)), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
            }

            for (i, zone) in layout.zones.enumerated() {
                let p = vp.screen(zone.label)
                let count = i < zoneCounts.count ? zoneCounts[i] : 0
                if mode == .crowd, hotspots.contains(where: { $0.zone == i }) {
                    label("\(zone.name) · \(CrowdMapFormat.number(count))", at: p, size: fontSize + 1, weight: .bold, pill: true)
                } else if mode == .crowd, count == 0 {
                    label("\(zone.name) · \(CrowdMapStrings.underThreshold)", at: p, color: .white.opacity(0.6))
                } else {
                    label(zone.name, at: p)
                }
            }
            for marker in layout.markers {
                let p = vp.screen(marker.point)
                context.fill(Path(ellipseIn: CGRect(x: p.x - 3.5, y: p.y - 3.5, width: 7, height: 7)), with: .color(.white.opacity(0.8)))
                if !marker.name.isEmpty {
                    label(marker.name, at: CGPoint(x: p.x, y: p.y + 14), size: fontSize - 2, weight: .medium, color: .white.opacity(0.8))
                }
            }
            if layout.isDemoLayout, layout.beach.count == 4, layout.sea.count == 4 {
                label("Plajă", at: vp.screen((layout.beach[0].x + layout.beach[2].x) / 2 - 150, (layout.beach[0].y + layout.beach[2].y) / 2),
                      size: fontSize, weight: .semibold, color: .white.opacity(0.85))
                label("Marea Neagră", at: vp.screen((layout.sea[0].x + layout.sea[2].x) / 2, (layout.sea[0].y + layout.sea[2].y) / 2),
                      size: fontSize, weight: .semibold, color: Color(red: 0.7, green: 0.82, blue: 1))
            }

            guard mode == .mesh else { return }
            // The range around "Tu".
            let youS = vp.screen(you), friendS = vp.screen(friend)
            let ring = CGFloat(rangeMetres) * vp.scale
            context.stroke(Path(ellipseIn: CGRect(x: youS.x - ring, y: youS.y - ring, width: ring * 2, height: ring * 2)),
                           with: .color(.white.opacity(0.55)), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
            context.stroke(Path(ellipseIn: CGRect(x: friendS.x - ring, y: friendS.y - ring, width: ring * 2, height: ring * 2)),
                           with: .color(CrowdPalette.friend.opacity(0.5)), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
            // The path, drawn as far as the request has got.
            if let mesh, mesh.delivered, reveal >= 0 {
                var line = Path()
                var drawn = 0
                for index in mesh.path {
                    if mesh.arrival[index] > reveal { break }
                    let p = vp.screen(mesh.x[index], mesh.y[index])
                    if drawn == 0 { line.move(to: p) } else { line.addLine(to: p) }
                    drawn += 1
                }
                if drawn > 1 {
                    context.stroke(line, with: .color(.black.opacity(0.55)), style: StrokeStyle(lineWidth: 6, lineCap: .round, lineJoin: .round))
                    context.stroke(line, with: .color(Color(red: 0.42, green: 0.66, blue: 1)), style: StrokeStyle(lineWidth: 3.2, lineCap: .round, lineJoin: .round))
                }
                if drawn == mesh.path.count, mesh.target != 1 {
                    var leg = Path()
                    leg.move(to: vp.screen(mesh.x[mesh.target], mesh.y[mesh.target]))
                    leg.addLine(to: friendS)
                    context.stroke(leg, with: .color(CrowdPalette.saw), style: StrokeStyle(lineWidth: 2.2, lineCap: .round, dash: [4, 4]))
                }
            }
            func marker(_ p: CGPoint, color: Color, name: String) {
                context.fill(Path(ellipseIn: CGRect(x: p.x - 8, y: p.y - 8, width: 16, height: 16)), with: .color(color))
                context.stroke(Path(ellipseIn: CGRect(x: p.x - 8, y: p.y - 8, width: 16, height: 16)), with: .color(.black.opacity(0.75)), lineWidth: 2)
                label(name, at: CGPoint(x: p.x + 4, y: p.y - 18), size: fontSize + 2, weight: .bold)
            }
            marker(friendS, color: CrowdPalette.friend, name: "Prieten")
            marker(youS, color: CrowdPalette.you, name: CrowdMapStrings.legendYou)
        }
        .allowsHitTesting(false)
    }
}
