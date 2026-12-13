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

/// The colours of the map: a near-black ground, quiet zones, a fine dust of dots.
enum CrowdPalette {
    /// The frame of the map, and the ground a little lighter (#0E1311), like the owner's reference.
    static let background = Color(red: 0.027, green: 0.039, blue: 0.035)
    static let ground = Color(red: 14 / 255, green: 19 / 255, blue: 17 / 255)
    static let beach = Color(red: 0.115, green: 0.108, blue: 0.095)
    static let seaTop = Color(red: 0.040, green: 0.085, blue: 0.150)
    static let seaBottom = Color(red: 0.028, green: 0.056, blue: 0.104)
    static let path = Color(red: 0.74, green: 0.80, blue: 0.76)
    static let bar = Color(red: 0.93, green: 0.90, blue: 0.84)

    /// Crowd density as the brightness of the dust, few to many: a dim blue-grey rising to a light
    /// grey (never a solid white), and a warm amber only for the top 5 % of the dots. Each step is
    /// (red, green, blue, alpha); no alpha is above 0.75, so that overlapping dots read as density.
    static let dustSteps: [(r: Double, g: Double, b: Double, a: Double)] = [
        (0.36, 0.45, 0.62, 0.50),
        (0.44, 0.54, 0.72, 0.55),
        (0.54, 0.64, 0.80, 0.60),
        (0.64, 0.72, 0.86, 0.65),
        (0.73, 0.79, 0.89, 0.68),
        (0.80, 0.84, 0.90, 0.70),
        (1.00, 0.74, 0.30, 0.75),
    ]
    /// Where each grey step starts, as a share of the busiest cell (to the power 0.8). The last
    /// step (amber) starts at the 95th percentile of the dots drawn, but never under `amberFloor`.
    static let dustBreaks: [Float] = [0, 0.07, 0.15, 0.26, 0.38, 0.52]
    static let amberFloor: Float = 0.60
    /// The same steps as colours, for the legend.
    static let heat: [Color] = dustSteps.map { Color(red: $0.r, green: $0.g, blue: $0.b).opacity(min(1, $0.a + 0.2)) }
    /// The soft glow behind the dots of a busy cell.
    static let glow = (r: 0.42, g: 0.55, b: 0.85)

    // The search.
    static let phoneRGB = (r: 0.50, g: 0.56, b: 0.64)
    static let phone = Color(red: 0.50, green: 0.56, blue: 0.64)
    /// #4A86E8: the phones that have received the request.
    static let receivedRGB = (r: 74.0 / 255, g: 134.0 / 255, b: 232.0 / 255)
    static let received = Color(red: 74.0 / 255, green: 134.0 / 255, blue: 232.0 / 255)
    static let saw = Color(red: 0.93, green: 0.66, blue: 0.22)
    static let signal = Color(red: 0.30, green: 0.78, blue: 0.60)
    static let you = Color.white
    static let friend = Color(red: 0.88, green: 0.33, blue: 0.60)
    static let wave = Color(red: 0.42, green: 0.66, blue: 1)
}

/// What the dots layer shows.
enum CrowdLayerMode: Equatable {
    case crowd
    case mesh
}

/// The size of one dust dot, in points: about 1.4 to 2.2 pt, a little larger when zoomed in.
enum CrowdDust {
    static func side(_ vp: CrowdViewport) -> CGFloat {
        let fit = max(0.85, min(1.25, vp.baseScale * 1.6))
        return max(1.4, min(2.2, 1.9 * fit * pow(vp.zoom, 0.4)))
    }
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
                    context.stroke(wave, with: .color(.white.opacity(0.09)), lineWidth: 1)
                    y += 34
                }
            }
            if !layout.beach.isEmpty { context.fill(path(layout.beach), with: .color(CrowdPalette.beach)) }
            let ground = path(layout.ground)
            context.fill(ground, with: .color(CrowdPalette.ground))
            context.stroke(ground, with: .color(.white.opacity(0.14)), lineWidth: 1)
            for hall in layout.halls where hall.count >= 3 {
                let p = path(hall)
                context.fill(p, with: .color(.white.opacity(0.04)))
                context.stroke(p, with: .color(.white.opacity(0.32)), lineWidth: 1.2)
            }
            for line in layout.paths where line.count >= 2 {
                var p = Path()
                for (i, point) in line.enumerated() {
                    let s = vp.screen(point)
                    if i == 0 { p.move(to: s) } else { p.addLine(to: s) }
                }
                context.stroke(p, with: .color(CrowdPalette.path.opacity(0.09)),
                               style: StrokeStyle(lineWidth: max(6, 22 * vp.scale), lineCap: .round, lineJoin: .round))
            }
            for bar in layout.bars {
                let a = vp.screen(Float(bar.rect.minX), Float(bar.rect.minY))
                let b = vp.screen(Float(bar.rect.maxX), Float(bar.rect.maxY))
                let r = CGRect(x: a.x, y: a.y, width: b.x - a.x, height: max(4, b.y - a.y))
                context.fill(Path(roundedRect: r, cornerRadius: 2), with: .color(CrowdPalette.bar.opacity(0.9)))
            }
        }
        .allowsHitTesting(false)
    }
}

// MARK: Dust

/// The dust of the map, in one Canvas pass: the part that does NOT change while a search plays.
/// Crowd mode draws the first n dots of each cell's seeded pool, n from the count, each in a
/// brightness that follows the local density; mesh mode draws the simulated phones in grey
/// (and orange or green for the few that saw the friend or have signal). Every dot is DRAWN
/// from a count: it is not a person and not a position (see `CrowdField`).
///
/// Redrawn when the minute, the mode, the phones or the viewport change, NOT on a step of the
/// search wave: that is `CrowdWaveLayer`, so the static dust is built once per picture. Dots are
/// tiny and slightly transparent; dots of one colour go into two paths with a different alpha,
/// so that where they overlap the picture gets brighter.
struct CrowdDustLayer: View, Equatable {
    let field: CrowdField
    let mode: CrowdLayerMode
    let minute: Int
    let mesh: MeshResult?
    let meshRevision: Int
    /// True once the search has been pressed (the orange phones are only dimmed before it).
    var searchStarted = true
    let viewport: CrowdViewport

    nonisolated static func == (a: Self, b: Self) -> Bool {
        a.field === b.field && a.mode == b.mode && a.minute == b.minute
            && a.meshRevision == b.meshRevision && a.searchStarted == b.searchStarted && a.viewport == b.viewport
    }

    var body: some View {
        Canvas { context, size in
            let vp = viewport
            let side = CrowdDust.side(vp)
            let half = side / 2
            let visible = CGRect(origin: .zero, size: size).insetBy(dx: -6, dy: -6)
            switch mode {
            case .crowd:
                let steps = CrowdPalette.dustSteps
                let n = field.cells.count
                let value = field.dotValue
                let scale = Float(field.heatScale)
                // A soft glow behind each busy cell, under the dots: density also reads as light.
                let radius = CGFloat(field.cellSize) * vp.scale * 0.95
                let gl = CrowdPalette.glow
                for i in 0..<n {
                    let count = field.count(minute: minute, cell: i)
                    guard count >= CrowdField.reportingThreshold else { continue }
                    let t = Double(pow(min(1, Float(count) / scale), 0.8))
                    let c = vp.screen(field.cells[i].centre)
                    guard visible.insetBy(dx: -radius, dy: -radius).contains(c) else { continue }
                    let color = Color(red: gl.r, green: gl.g, blue: gl.b)
                    context.fill(
                        Path(ellipseIn: CGRect(x: c.x - radius, y: c.y - radius, width: radius * 2, height: radius * 2)),
                        with: .radialGradient(Gradient(colors: [color.opacity(0.03 + 0.20 * t), color.opacity(0)]),
                                              center: c, startRadius: 0, endRadius: radius))
                }
                // First the density of every dot, then the colour: amber is the top 5 % of what is drawn.
                var drawn: [(rect: CGRect, t: Float, k: Int)] = []
                drawn.reserveCapacity(CrowdField.dotBudget)
                var histogram = [Int](repeating: 0, count: 64)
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
                        // A little jitter per dot, so that a step of the ramp has a soft edge, not a straight one.
                        let jitter = Float((k &* 2_654_435_761) & 0xFFFF) / 65_535 - 0.5
                        let t = pow(max(local, 0) / scale, 0.8) + jitter * 0.14
                        histogram[min(63, max(0, Int(t * 64)))] += 1
                        drawn.append((CGRect(x: p.x - half, y: p.y - half, width: side, height: side), t, k))
                    }
                }
                var amberFrom = CrowdPalette.amberFloor
                var seen = 0
                for bin in stride(from: 63, through: 0, by: -1) {
                    seen += histogram[bin]
                    if Double(seen) > Double(drawn.count) * 0.05 { amberFrom = max(amberFrom, Float(bin + 1) / 64); break }
                }
                var paths = [Path](repeating: Path(), count: steps.count * 2)
                for dot in drawn {
                    var step = 0
                    if dot.t >= amberFrom { step = steps.count - 1 }
                    else { while step < steps.count - 2, dot.t >= CrowdPalette.dustBreaks[step + 1] { step += 1 } }
                    paths[step * 2 + (dot.k & 1)].addRect(dot.rect)
                }
                for (i, p) in paths.enumerated() {
                    let s = steps[i / 2]
                    context.fill(p, with: .color(Color(red: s.r, green: s.g, blue: s.b).opacity(i % 2 == 0 ? s.a * 0.84 : s.a)))
                }
            case .mesh:
                guard let mesh else { return }
                var grey = [Path](repeating: Path(), count: 3)
                var orange = Path(), green = Path()
                for i in 2..<mesh.x.count {
                    let p = vp.screen(mesh.x[i], mesh.y[i])
                    guard visible.contains(p) else { continue }
                    let r = CGRect(x: p.x - half, y: p.y - half, width: side, height: side)
                    switch mesh.kind[i] {
                    case 1: orange.addRect(r)
                    case 2: green.addRect(r)
                    default: grey[i % 3].addRect(r)
                    }
                }
                let g = CrowdPalette.phoneRGB
                for (k, alpha) in [0.45, 0.55, 0.65].enumerated() {
                    context.fill(grey[k], with: .color(Color(red: g.r, green: g.g, blue: g.b).opacity(alpha)))
                }
                context.fill(green, with: .color(CrowdPalette.signal.opacity(0.9)))
                // Before the search the orange (saw the friend) is dimmer: it is not known yet.
                context.fill(orange, with: .color(CrowdPalette.saw.opacity(searchStarted ? 0.92 : 0.6)))
            }
        }
        .allowsHitTesting(false)
    }
}

/// The dots that have received the request, blue, on top of the dust. The only layer that
/// changes on a step of the search wave: it draws a prefix of `MeshResult.waveOrder`, which is
/// already sorted by arrival, so a step costs the dots reached so far and nothing else.
struct CrowdWaveLayer: View, Equatable {
    let mesh: MeshResult?
    let meshRevision: Int
    /// Seconds of the search that have played; negative before the search.
    let reveal: Float
    let viewport: CrowdViewport

    nonisolated static func == (a: Self, b: Self) -> Bool {
        a.meshRevision == b.meshRevision && a.reveal == b.reveal && a.viewport == b.viewport
    }

    var body: some View {
        Canvas { context, size in
            guard let mesh, reveal >= 0 else { return }
            let vp = viewport
            let side = CrowdDust.side(vp)
            let half = side / 2
            let visible = CGRect(origin: .zero, size: size).insetBy(dx: -6, dy: -6)
            // First phone that arrives after `reveal`.
            var lo = 0, hi = mesh.waveArrival.count
            while lo < hi {
                let mid = (lo + hi) / 2
                if mesh.waveArrival[mid] <= reveal { lo = mid + 1 } else { hi = mid }
            }
            var paths = [Path(), Path()]
            for j in 0..<lo {
                let i = Int(mesh.waveOrder[j])
                let p = vp.screen(mesh.x[i], mesh.y[i])
                guard visible.contains(p) else { continue }
                paths[j & 1].addRect(CGRect(x: p.x - half, y: p.y - half, width: side, height: side))
            }
            context.fill(paths[0], with: .color(CrowdPalette.received.opacity(0.86)))
            context.fill(paths[1], with: .color(CrowdPalette.received.opacity(0.94)))
        }
        .allowsHitTesting(false)
    }
}

// MARK: Labels

enum CrowdText {
    /// Light text with a 3 pt black halo at 0.9 alpha (eight copies 1.5 pt around it), so that it
    /// reads over a busy field of dots without a pill behind it.
    static func draw(_ context: GraphicsContext, _ text: Text, color: Color, at point: CGPoint, anchor: UnitPoint = .center) {
        let dark = context.resolve(text.foregroundStyle(Color.black.opacity(0.9)))
        let light = context.resolve(text.foregroundStyle(color))
        for i in 0..<8 {
            let angle = Double(i) * .pi / 4
            context.draw(dark, at: CGPoint(x: point.x + 1.5 * cos(angle), y: point.y + 1.5 * sin(angle)), anchor: anchor)
        }
        context.draw(light, at: point, anchor: anchor)
    }

    static func measure(_ context: GraphicsContext, _ text: Text) -> CGSize {
        context.resolve(text).measure(in: CGSize(width: 400, height: 40))
    }
}

/// The names of the zones and, in crowd mode, a small quiet number under each. Redrawn when the
/// minute, the mode, a selection or the viewport changes, never on a step of the search wave.
struct CrowdLabelsLayer: View, Equatable {
    let field: CrowdField
    let mode: CrowdLayerMode
    let minute: Int
    let zoneCounts: [Int]
    let selectedZone: Int?
    let viewport: CrowdViewport

    nonisolated static func == (a: Self, b: Self) -> Bool {
        a.field === b.field && a.mode == b.mode && a.minute == b.minute
            && a.selectedZone == b.selectedZone && a.viewport == b.viewport
    }

    var body: some View {
        Canvas { context, size in
            let vp = viewport
            let layout = field.layout
            let fontSize = min(15, 12 + (vp.zoom - 1) * 0.8)
            // At the home zoom a label never leaves the frame: 16 pt of padding on the sides.
            let inset: CGFloat = 16

            // Labels keep clear of each other: one that would overlap a placed label moves down or up.
            var placed: [CGRect] = []
            func label(_ text: String, sub: String? = nil, at start: CGPoint, size fontPt: CGFloat = fontSize,
                       weight: Font.Weight = .medium, color: Color = .white.opacity(0.95)) {
                let name = Text(text).font(.system(size: fontPt, weight: weight))
                let s = CrowdText.measure(context, name)
                var subText: Text?
                var subSize = CGSize.zero
                if let sub {
                    let t = Text(sub).font(.system(size: fontPt - 1.5, weight: .medium).monospacedDigit())
                    subText = t
                    subSize = CrowdText.measure(context, t)
                }
                let height = s.height + (sub == nil ? 0 : subSize.height - 1)
                let width = max(s.width, subSize.width)
                var point = start
                for step in [0, 1, -1, 2, -2, 3] as [CGFloat] {
                    var candidate = CGPoint(x: start.x, y: start.y + step * (height + 4))
                    if vp.zoom <= 1.02 {
                        candidate.x = min(max(candidate.x, inset + width / 2), max(inset + width / 2, size.width - inset - width / 2))
                    }
                    let box = CGRect(x: candidate.x - width / 2 - 2, y: candidate.y - height / 2 - 2, width: width + 4, height: height + 4)
                    point = candidate
                    if !placed.contains(where: { $0.intersects(box) }) { break }
                }
                placed.append(CGRect(x: point.x - width / 2 - 2, y: point.y - height / 2 - 2, width: width + 4, height: height + 4))
                CrowdText.draw(context, name, color: color, at: CGPoint(x: point.x, y: point.y - height / 2 + s.height / 2))
                if let subText {
                    CrowdText.draw(context, subText, color: .white.opacity(0.86), at: CGPoint(x: point.x, y: point.y + height / 2 - subSize.height / 2))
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
                context.stroke(outline, with: .color(.white.opacity(0.85)), style: StrokeStyle(lineWidth: 1.2, dash: [5, 4]))
            }

            for (i, zone) in layout.zones.enumerated() {
                let p = vp.screen(zone.label)
                if mode == .crowd {
                    let count = i < zoneCounts.count ? zoneCounts[i] : 0
                    label(zone.name, sub: count > 0 ? CrowdMapFormat.number(count) : CrowdMapStrings.underThreshold, at: p)
                } else {
                    label(zone.name, at: p)
                }
            }
            for marker in layout.markers {
                let p = vp.screen(marker.point)
                context.fill(Path(ellipseIn: CGRect(x: p.x - 3, y: p.y - 3, width: 6, height: 6)), with: .color(.white.opacity(0.7)))
                if !marker.name.isEmpty {
                    label(marker.name, at: CGPoint(x: p.x, y: p.y + 13), size: fontSize - 2, weight: .regular, color: .white.opacity(0.75))
                }
            }
            if layout.isDemoLayout, layout.beach.count == 4, layout.sea.count == 4 {
                label("Plajă", at: vp.screen((layout.beach[0].x + layout.beach[2].x) / 2 - 150, (layout.beach[0].y + layout.beach[2].y) / 2),
                      weight: .regular, color: .white.opacity(0.62))
                label("Marea Neagră", at: vp.screen((layout.sea[0].x + layout.sea[2].x) / 2, (layout.sea[0].y + layout.sea[2].y) / 2),
                      weight: .regular, color: Color(red: 0.62, green: 0.74, blue: 0.92).opacity(0.85))
            }
        }
        .allowsHitTesting(false)
    }
}

// MARK: Search overlay

/// "Tu" and "Prieten", the range rings and the path of the search, drawn as far as the request
/// has got. Mesh mode only; thin lines, so it is cheap on every step of the wave.
struct CrowdSearchLayer: View, Equatable {
    let mesh: MeshResult?
    let reveal: Float
    let you: CrowdPoint
    let friend: CrowdPoint
    let rangeMetres: Double
    let viewport: CrowdViewport

    nonisolated static func == (a: Self, b: Self) -> Bool {
        a.reveal == b.reveal && a.you == b.you && a.friend == b.friend
            && a.rangeMetres == b.rangeMetres && a.viewport == b.viewport && a.meshID == b.meshID
    }

    nonisolated private var meshID: Int { mesh.map { $0.x.count &* 31 &+ $0.reachedCount } ?? -1 }

    var body: some View {
        Canvas { context, size in
            let vp = viewport
            let fontSize = min(15, 12.5 + (vp.zoom - 1) * 0.8)
            let youS = vp.screen(you), friendS = vp.screen(friend)
            // The range around "Tu" (dashed) and around the friend (faint).
            let ring = CGFloat(rangeMetres) * vp.scale
            context.stroke(Path(ellipseIn: CGRect(x: youS.x - ring, y: youS.y - ring, width: ring * 2, height: ring * 2)),
                           with: .color(.white.opacity(0.55)), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
            context.stroke(Path(ellipseIn: CGRect(x: friendS.x - ring, y: friendS.y - ring, width: ring * 2, height: ring * 2)),
                           with: .color(CrowdPalette.friend.opacity(0.45)), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
            // The path: thin and blue, with a soft dark casing.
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
                    context.stroke(line, with: .color(.black.opacity(0.5)), style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
                    context.stroke(line, with: .color(CrowdPalette.wave), style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
                }
                if drawn == mesh.path.count, mesh.target != 1 {
                    var leg = Path()
                    leg.move(to: vp.screen(mesh.x[mesh.target], mesh.y[mesh.target]))
                    leg.addLine(to: friendS)
                    context.stroke(leg, with: .color(CrowdPalette.saw), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [3, 3]))
                }
            }
            // The names sit 14 pt clear of the dot ("Tu" above, "Prieten" below), with a black halo.
            func marker(_ p: CGPoint, color: Color, name: String, labelDy: CGFloat) {
                let r = CGRect(x: p.x - 6.5, y: p.y - 6.5, width: 13, height: 13)
                context.fill(Path(ellipseIn: r.insetBy(dx: -1.5, dy: -1.5)), with: .color(.black.opacity(0.6)))
                context.fill(Path(ellipseIn: r), with: .color(color))
                let text = Text(name).font(.system(size: fontSize, weight: .semibold))
                let s = CrowdText.measure(context, text)
                var x = p.x
                if vp.zoom <= 1.02 { x = min(max(x, 16 + s.width / 2), max(16 + s.width / 2, size.width - 16 - s.width / 2)) }
                CrowdText.draw(context, text, color: .white, at: CGPoint(x: x, y: p.y + labelDy))
            }
            marker(friendS, color: CrowdPalette.friend, name: "Prieten", labelDy: 21)
            marker(youS, color: CrowdPalette.you, name: CrowdMapStrings.legendYou, labelDy: -21)
        }
        .allowsHitTesting(false)
    }
}
