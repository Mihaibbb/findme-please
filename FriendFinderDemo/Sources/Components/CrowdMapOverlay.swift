import FriendFinderKit
import MapKit
import SwiftUI

/// A friend's disc, a place's pin or the meeting flag, which the crowd badges keep clear of.
struct CrowdObstacle {
    let coordinate: CLLocationCoordinate2D
    /// What the marker covers on screen, in points (a square around its centre).
    let size: CGFloat
    /// How far the marker's centre is from its coordinate, downwards, in points (the flag is
    /// anchored by its foot).
    var centerDown: CGFloat = 0
}

/// The crowd layer on the map: one badge per crowded cell, merged with its neighbours when the map
/// is zoomed out (`CrowdClusters`), at most `CrowdClusters.maxIcons` on screen, never closer than
/// `CrowdClusters.spacing` to each other.
///
/// Drawn over the map but under the names, the discs of friends who are moved or grouped
/// (`NearMeOverlay`) and my own marker. Friends' discs, the places' pins and the meeting flag are
/// map annotations, which an overlay cannot go below, so a badge never overlaps one: it steps
/// aside, whole, to the nearest free spot (or is left out when there is none). The same goes for my
/// dot and my "Tu", and for the badges placed before it. The badges are not touchable and not read
/// by VoiceOver; the legend describes them.
struct CrowdMapOverlay: View {
    let proxy: MapProxy
    let camera: LiveCamera
    let cells: [CrowdCellState]
    let obstacles: [CrowdObstacle]
    let me: CLLocationCoordinate2D?

    /// A step-aside spot is looked for at these distances from the cell's own spot, in points, in
    /// eight directions at each.
    /// The space two badges keep between them, in points.
    static let badgeGap: CGFloat = 4

    private static let stepDistances: [CGFloat] = [26, 38, 50, 62]
    private static let stepDirections: [(CGFloat, CGFloat)] = [
        (1, -1), (-1, -1), (1, 1), (-1, 1), (1, 0), (-1, 0), (0, -1), (0, 1)
    ]

    var body: some View {
        // Reading the camera makes this view follow every move of the map.
        _ = camera.camera
        return GeometryReader { geometry in
            let screen = CGRect(origin: .zero, size: geometry.size).insetBy(dx: -20, dy: -20)
            let spots = CrowdClusters.spots(cells, cellPoints: cellPoints(), visible: screen) { point(of: $0) }
            ForEach(Self.placed(spots, around: blockedRects()), id: \.id) { badge in
                CrowdBadge(level: badge.level)
                    .position(badge.point)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func point(of coordinate: Coordinate) -> CGPoint? {
        proxy.convert(CLLocationCoordinate2D(latitude: coordinate.latitude, longitude: coordinate.longitude), to: .local)
    }

    /// How wide one crowd cell is on screen now, in points.
    private func cellPoints() -> CGFloat {
        guard let first = cells.first else { return 0 }
        let here = first.cell
        guard let a = point(of: here.center), let b = point(of: CrowdCell(row: here.row, col: here.col + 1).center) else { return 0 }
        return hypot(a.x - b.x, a.y - b.y)
    }

    /// Where the discs, pins, the flag and I are on screen.
    private func blockedRects() -> [CGRect] {
        var rects = obstacles.compactMap { obstacle in
            proxy.convert(obstacle.coordinate, to: .local).map {
                CGRect(
                    x: $0.x - obstacle.size / 2, y: $0.y + obstacle.centerDown - obstacle.size / 2,
                    width: obstacle.size, height: obstacle.size
                )
            }
        }
        if let me, let mine = proxy.convert(me, to: .local) {
            rects.append(MeMarker.occupiedRect(center: mine))
        }
        return rects
    }

    struct Placed {
        let id: String
        let level: CrowdLevel
        let point: CGPoint
    }

    /// Each badge, strongest first, at its own spot when no marker and no badge placed before it
    /// is under it, else at the nearest of the step-aside spots that is clear; left out when none is.
    static func placed(_ spots: [CrowdSpot], around fixed: [CGRect]) -> [Placed] {
        var blocked = fixed
        var result: [Placed] = []
        for spot in spots {
            let side = CrowdStyle.badgeSize(spot.icon.level)
            guard let point = freeSpot(near: spot.point, side: side, blocked: blocked) else { continue }
            result.append(Placed(id: spot.icon.id, level: spot.icon.level, point: point))
            // The next badge keeps `badgeGap` from this one, whether it stays or steps aside.
            blocked.append(CGRect(x: point.x - side / 2 - Self.badgeGap, y: point.y - side / 2 - Self.badgeGap, width: side + 2 * Self.badgeGap, height: side + 2 * Self.badgeGap))
        }
        return result
    }

    private static func freeSpot(near point: CGPoint, side: CGFloat, blocked: [CGRect]) -> CGPoint? {
        func isFree(_ spot: CGPoint) -> Bool {
            let badge = CGRect(x: spot.x - side / 2, y: spot.y - side / 2, width: side, height: side)
            return !blocked.contains { $0.intersects(badge) }
        }
        if isFree(point) { return point }
        for distance in stepDistances {
            for (dx, dy) in stepDirections {
                let length = hypot(dx, dy)
                let spot = CGPoint(x: point.x + dx / length * distance, y: point.y + dy / length * distance)
                if isFree(spot) { return spot }
            }
        }
        return nil
    }
}
