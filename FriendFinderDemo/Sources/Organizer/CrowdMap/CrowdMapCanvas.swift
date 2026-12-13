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
    static let background = Color(red: 0.020, green: 0.022, blue: 0.022)
    static let ground = Color(red: 0.058, green: 0.065, blue: 0.065)
    static let beach = Color(red: 0.105, green: 0.098, blue: 0.088)
    static let seaTop = Color(red: 0.034, green: 0.070, blue: 0.122)
    static let seaBottom = Color(red: 0.026, green: 0.050, blue: 0.092)
    static let path = Color(red: 0.74, green: 0.80, blue: 0.76)
    static let bar = Color(red: 0.93, green: 0.90, blue: 0.84)

    /// Crowd density as the brightness of the dust, few to many: a dim grey-blue, then white,
    /// and a warm amber only for the fullest cells. Each step is (red, green, blue, alpha).
    static let dustSteps: [(r: Double, g: Double, b: Double, a: Double)] = [
        (0.40, 0.48, 0.64, 0.55),
        (0.50, 0.60, 0.80, 0.62),
        (0.64, 0.74, 0.93, 0.68),
        (0.82, 0.88, 0.98, 0.74),
        (0.97, 0.97, 0.98, 0.80),
        (1.00, 0.90, 0.66, 0.86),
        (1.00, 0.79, 0.38, 0.90),
        (1.00, 0.67, 0.20, 0.92),
    ]
    /// Where each step starts, as a share of the busiest cell (to the power 0.8): the warm steps
    /// are only for the fullest cells.
    static let dustBreaks: [Float] = [0, 0.08, 0.17, 0.28, 0.42, 0.60, 0.76, 0.90]
    /// The same steps as colours, for the legend.
    static let heat: [Color] = dustSteps.map { Color(red: $0.r, green: $0.g, blue: $0.b).opacity(min(1, $0.a + 0.1)) }

    // The search.
    static let phoneRGB = (r: 0.62, g: 0.66, b: 0.72)
    static let phone = Color(red: 0.62, green: 0.66, blue: 0.72)
    static let received = Color(red: 0.31, green: 0.54, blue: 0.93)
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
                    context.stroke(wave, with: .color(.white.opacity(0.06)), lineWidth: 1)
                    y += 34
                }
            }
            if !layout.beach.isEmpty { context.fill(path(layout.beach), with: .color(CrowdPalette.beach)) }
            let ground = path(layout.ground)
            context.fill(ground, with: .color(CrowdPalette.ground))
            context.stroke(ground, with: .color(.white.opacity(0.10)), lineWidth: 1)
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
                context.stroke(p, with: .color(CrowdPalette.path.opacity(0.07)),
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
    let viewport: CrowdViewport

    nonisolated static func == (a: Self, b: Self) -> Bool {
        a.field === b.field && a.mode == b.mode && a.minute == b.minute
            && a.meshRevision == b.meshRevision && a.viewport == b.viewport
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
                var paths = [Path](repeating: Path(), count: steps.count * 2)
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
                        // A little jitter per dot, so that a step of the ramp has a soft edge, not a straight one.
                        let jitter = Float((k &* 2_654_435_761) & 0xFFFF) / 65_535 - 0.5
                        let t = pow(max(local, 0) / scale, 0.8) + jitter * 0.14
                        var step = 0
                        while step < steps.count - 1, t >= CrowdPalette.dustBreaks[step + 1] { step += 1 }
                        paths[step * 2 + (k & 1)].addRect(CGRect(x: p.x - half, y: p.y - half, width: side, height: side))
                    }
                }
                for (i, p) in paths.enumerated() {
                    let s = steps[i / 2]
                    context.fill(p, with: .color(Color(red: s.r, green: s.g, blue: s.b).opacity(i % 2 == 0 ? s.a * 0.86 : s.a)))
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
                for (k, alpha) in [0.50, 0.62, 0.74].enumerated() {
                    context.fill(grey[k], with: .color(Color(red: g.r, green: g.g, blue: g.b).opacity(alpha)))
                }
                context.fill(green, with: .color(CrowdPalette.signal.opacity(0.9)))
                context.fill(orange, with: .color(CrowdPalette.saw.opacity(0.92)))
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
            context.fill(paths[0], with: .color(CrowdPalette.received.opacity(0.80)))
            context.fill(paths[1], with: .color(CrowdPalette.received.opacity(0.94)))
        }
        .allowsHitTesting(false)
    }
}

// MARK: Labels

enum CrowdText {
    /// Plain light text with a soft dark halo, so that it reads over the dust without a pill.
    static func draw(_ context: GraphicsContext, _ resolved: GraphicsContext.ResolvedText, at point: CGPoint, anchor: UnitPoint = .center) {
        context.drawLayer { layer in
            layer.addFilter(.shadow(color: .black.opacity(0.9), radius: 2, x: 0, y: 0))
            layer.addFilter(.shadow(color: .black.opacity(0.7), radius: 1, x: 0, y: 0))
            layer.draw(resolved, at: point, anchor: anchor)
        }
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
        Canvas { context, _ in
            let vp = viewport
            let layout = field.layout
            let fontSize = min(15, 12 + (vp.zoom - 1) * 0.8)

            // Labels keep clear of each other: one that would overlap a placed label moves down or up.
            var placed: [CGRect] = []
            func label(_ text: String, sub: String? = nil, at start: CGPoint, size: CGFloat = fontSize,
                       weight: Font.Weight = .medium, color: Color = .white.opacity(0.92)) {
                let resolved = context.resolve(Text(text).font(.system(size: size, weight: weight)).foregroundStyle(color))
                let s = resolved.measure(in: CGSize(width: 400, height: 40))
                var subResolved: GraphicsContext.ResolvedText?
                var subSize = CGSize.zero
                if let sub {
                    let r = context.resolve(Text(sub).font(.system(size: size - 1.5, weight: .medium).monospacedDigit()).foregroundStyle(.white.opacity(0.84)))
                    subResolved = r
                    subSize = r.measure(in: CGSize(width: 400, height: 40))
                }
                let height = s.height + (sub == nil ? 0 : subSize.height - 1)
                let width = max(s.width, subSize.width)
                var point = start
                for step in [0, 1, -1, 2, -2, 3] as [CGFloat] {
                    let candidate = CGPoint(x: start.x, y: start.y + step * (height + 4))
                    let box = CGRect(x: candidate.x - width / 2 - 2, y: candidate.y - height / 2 - 2, width: width + 4, height: height + 4)
                    point = candidate
                    if !placed.contains(where: { $0.intersects(box) }) { break }
                }
                placed.append(CGRect(x: point.x - width / 2 - 2, y: point.y - height / 2 - 2, width: width + 4, height: height + 4))
                let nameY = point.y - height / 2 + s.height / 2
                CrowdText.draw(context, resolved, at: CGPoint(x: point.x, y: nameY))
                if let subResolved {
                    CrowdText.draw(context, subResolved, at: CGPoint(x: point.x, y: point.y + height / 2 - subSize.height / 2))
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
        Canvas { context, _ in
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
            func marker(_ p: CGPoint, color: Color, name: String) {
                let r = CGRect(x: p.x - 6.5, y: p.y - 6.5, width: 13, height: 13)
                context.fill(Path(ellipseIn: r.insetBy(dx: -1.5, dy: -1.5)), with: .color(.black.opacity(0.55)))
                context.fill(Path(ellipseIn: r), with: .color(color))
                let resolved = context.resolve(Text(name).font(.system(size: fontSize, weight: .semibold)).foregroundStyle(.white))
                let s = resolved.measure(in: CGSize(width: 200, height: 40))
                CrowdText.draw(context, resolved, at: CGPoint(x: p.x + 11 + s.width / 2, y: p.y - 12))
            }
            marker(friendS, color: CrowdPalette.friend, name: "Prieten")
            marker(youS, color: CrowdPalette.you, name: CrowdMapStrings.legendYou)
        }
        .allowsHitTesting(false)
    }
}
