import FriendFinderKit
import SwiftUI

// "Pe unde ai fost": the venue's outline and halls with the places this phone visited marked
// and joined in the order of the visit. The venue is the file the app already has
// (`VenuePlan`); the visits are the person's diary. All of it is drawn on the phone, in a
// `Canvas`; nothing is sent. Positions in the model are metres on a flat plane, never
// latitude and longitude, and nothing here is ever logged or printed.

/// A point of the drawing: metres from the left and from the top of the drawn area.
struct WrappedMapPoint: Equatable, Sendable {
    var x: Double
    var y: Double
}

/// One place of the venue the phone visited.
struct WrappedMapStop: Equatable, Sendable, Identifiable {
    /// 1, 2, 3 in the order the phone first arrived.
    let number: Int
    let name: String
    let minutes: Int
    let point: WrappedMapPoint
    /// The place the phone stayed at longest.
    let isTop: Bool
    /// The hall's polygon, when the place is a hall (it is filled on the map).
    let zone: [WrappedMapPoint]

    var id: Int { number }
}

/// The picture: the outline, the halls, the stops and the route through them.
struct WrappedMap: Equatable, Sendable {
    /// The size of the drawn area, in metres.
    let width: Double
    let height: Double
    let outline: [WrappedMapPoint]
    let zones: [[WrappedMapPoint]]
    let stops: [WrappedMapStop]
    /// The points of the route in the order of the visit; a place the phone came back to appears twice.
    let route: [WrappedMapPoint]

    var top: WrappedMapStop? { stops.first(where: \.isTop) }

    /// The stops that fit in the diary. A visit whose place is not in the venue file cannot be
    /// drawn and is left out (and not counted). `nil` when no visit can be drawn.
    static func make(diary: FestivalDiary, plan: VenuePlan?) -> WrappedMap? {
        guard let plan else { return nil }
        let projection = LocalProjection(origin: plan.centerCoordinate)

        func key(_ name: String) -> String { name.trimmingCharacters(in: .whitespaces).lowercased() }
        var places: [String: (metres: (east: Double, north: Double), zone: [VenuePoint])] = [:]
        for zone in plan.zones {
            places[key(zone.name)] = (projection.metres(zone.label.coordinate), zone.polygon)
        }
        for point in plan.points where places[key(point.name)] == nil {
            places[key(point.name)] = (projection.metres(point.coordinate.coordinate), [])
        }

        var minutesAt: [String: Int] = [:]
        for visit in diary.visits where places[key(visit.place)] != nil {
            minutesAt[key(visit.place), default: 0] += visit.minutes
        }
        // The order: the route when the diary has one, then any visited place it does not name.
        var order: [String] = []
        var routeKeys: [String] = []
        for name in diary.route.map(key) where places[name] != nil {
            if routeKeys.last != name { routeKeys.append(name) }
            if !order.contains(name) { order.append(name) }
        }
        for visit in diary.visits.map({ key($0.place) }) where places[visit] != nil && !order.contains(visit) {
            order.append(visit)
        }
        guard !order.isEmpty else { return nil }
        for name in order where !routeKeys.contains(name) { routeKeys.append(name) }

        let topKey = order.max { a, b in
            let (ma, mb) = (minutesAt[a] ?? 0, minutesAt[b] ?? 0)
            return ma != mb ? ma < mb : a > b
        }

        // The drawn area: the outline, the halls and the stops, with a little room.
        let outline = plan.outline.map { projection.metres($0.coordinate) }
        let zonePolygons = plan.zones.map { $0.polygon.map { projection.metres($0.coordinate) } }
        let stopMetres = order.compactMap { places[$0]?.metres }
        let everyPoint = outline + zonePolygons.flatMap { $0 } + stopMetres
        guard let minEast = everyPoint.map(\.east).min(), let maxEast = everyPoint.map(\.east).max(),
              let minNorth = everyPoint.map(\.north).min(), let maxNorth = everyPoint.map(\.north).max()
        else { return nil }
        let margin = 8.0
        func place(_ m: (east: Double, north: Double)) -> WrappedMapPoint {
            WrappedMapPoint(x: m.east - minEast + margin, y: maxNorth - m.north + margin)
        }

        // The names the person sees come from the venue file, not from the diary's spelling.
        var names: [String: String] = [:]
        for zone in plan.zones { names[key(zone.name)] = zone.name }
        for point in plan.points where names[key(point.name)] == nil { names[key(point.name)] = point.name }

        let stops = order.enumerated().map { index, name in
            WrappedMapStop(
                number: index + 1, name: names[name] ?? name, minutes: minutesAt[name] ?? 0,
                point: place(places[name]?.metres ?? (0, 0)), isTop: name == topKey,
                zone: (places[name]?.zone ?? []).map { place(projection.metres($0.coordinate)) }
            )
        }
        return WrappedMap(
            width: maxEast - minEast + 2 * margin, height: maxNorth - minNorth + 2 * margin,
            outline: outline.map(place), zones: zonePolygons.map { $0.map(place) },
            stops: stops, route: routeKeys.compactMap { places[$0]?.metres }.map(place)
        )
    }
}

/// The map as a `Canvas`. `elapsed` is the time since the card showed it: the outline is drawn
/// first, then the route walks from stop to stop and each stop pops in when it is reached, and
/// the longest stay pulses. With `elapsed` large (shared, Reduce Motion) it is the final picture.
struct WrappedMapView: View {
    let map: WrappedMap
    let highlight: Color
    let elapsed: Double
    let large: Bool

    private static let outlineSeconds = 0.9
    private static let segmentSeconds = 0.55

    var body: some View {
        Canvas { context, size in
            guard map.width > 0, map.height > 0 else { return }
            let scale = min(size.width / map.width, size.height / map.height)
            let origin = CGPoint(x: (size.width - map.width * scale) / 2, y: (size.height - map.height * scale) / 2)
            func point(_ p: WrappedMapPoint) -> CGPoint { CGPoint(x: origin.x + p.x * scale, y: origin.y + p.y * scale) }
            func path(_ points: [WrappedMapPoint], closed: Bool) -> Path {
                var path = Path()
                guard let first = points.first else { return path }
                path.move(to: point(first))
                for p in points.dropFirst() { path.addLine(to: point(p)) }
                if closed { path.closeSubpath() }
                return path
            }

            // The building: it draws itself, then fills.
            let outlineProgress = min(1, max(0, elapsed / Self.outlineSeconds))
            let outlinePath = path(map.outline, closed: true)
            context.fill(outlinePath, with: .color(.white.opacity(0.08 * outlineProgress)))
            context.stroke(
                outlinePath.trimmedPath(from: 0, to: outlineProgress),
                with: .color(.white.opacity(0.6)), style: StrokeStyle(lineWidth: large ? 2.4 : 2, lineJoin: .round)
            )
            // The halls.
            let visitedZones = map.stops.map(\.zone)
            for zone in map.zones where zone.count >= 3 {
                let isVisited = visitedZones.contains(zone)
                let zonePath = path(zone, closed: true)
                context.fill(zonePath, with: .color(.white.opacity((isVisited ? 0.14 : 0.04) * outlineProgress)))
                context.stroke(zonePath, with: .color(.white.opacity((isVisited ? 0.45 : 0.28) * outlineProgress)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            }

            // The route walks from stop to stop.
            let routeStart = Self.outlineSeconds * 0.8
            let line = StrokeStyle(lineWidth: large ? 4 : 3.5, lineCap: .round, lineJoin: .round)
            for index in map.route.indices.dropFirst() {
                let from = point(map.route[index - 1]), to = point(map.route[index])
                let t = min(1, max(0, (elapsed - routeStart - Double(index - 1) * Self.segmentSeconds) / Self.segmentSeconds))
                guard t > 0 else { continue }
                var segment = Path()
                segment.move(to: from)
                segment.addLine(to: CGPoint(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t))
                context.stroke(segment, with: .color(highlight), style: line)
            }

            // The stops pop in when the route reaches them (the first one when the route starts).
            // Discs shrink when stops are close, so two numbers never overlap.
            var radius: CGFloat = large ? 13 : 11
            let centers = map.stops.map { point($0.point) }
            var closest = CGFloat.greatestFiniteMagnitude
            for i in centers.indices {
                for j in centers.indices where j > i {
                    closest = min(closest, hypot(centers[i].x - centers[j].x, centers[i].y - centers[j].y))
                }
            }
            if closest < radius * 2 + 3 { radius = max(7, (closest - 3) / 2) }
            for stop in map.stops {
                let reachedAt = routeStart + Double(firstIndex(of: stop) ?? 0) * Self.segmentSeconds
                let t = min(1, max(0, (elapsed - reachedAt) / 0.35))
                guard t > 0 else { continue }
                let eased = 1 + 2.2 * pow(t - 1, 3) + 1.2 * pow(t - 1, 2)   // a small overshoot
                let center = point(stop.point)
                var r = radius * CGFloat(eased) * (stop.isTop ? 1.15 : 1)
                if stop.isTop, t >= 1 {
                    // The longest stay: a ring that breathes (still at full when shared).
                    let breathe = elapsed >= 90 ? 0.5 : 0.5 + 0.5 * sin((elapsed - reachedAt) * 3)
                    let ring = r + 4 + 5 * CGFloat(breathe)
                    context.stroke(Path(ellipseIn: CGRect(x: center.x - ring, y: center.y - ring, width: ring * 2, height: ring * 2)),
                                   with: .color(highlight.opacity(0.95 - 0.4 * breathe)), lineWidth: 2)
                }
                r = max(0, r)
                context.fill(Path(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)),
                             with: .color(.white))
                let label = Text("\(stop.number)")
                    .font(.system(size: radius >= 11 ? (large ? 15 : 13) : 11, weight: .heavy, design: .rounded))
                    .foregroundColor(.black)
                context.draw(label, at: center, anchor: .center)
            }
        }
        .accessibilityHidden(true)
    }

    /// Where the stop first appears in the route (0 for the first place of the route).
    private func firstIndex(of stop: WrappedMapStop) -> Int? {
        map.route.firstIndex(of: stop.point)
    }
}
