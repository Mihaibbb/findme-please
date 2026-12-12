import FriendFinderKit
import MapKit
import SwiftUI

/// A friend's disc or a place's pin, which the crowd badges give way to.
struct CrowdObstacle {
    let coordinate: CLLocationCoordinate2D
    /// What the marker covers on screen, in points.
    let size: CGFloat
}

/// The crowd layer on the map: one badge per crowded cell, merged with its neighbours when the map
/// is zoomed out (`CrowdClusters`), at most `CrowdClusters.maxIcons` on screen.
///
/// Drawn over the map but under the names and my own marker. Friends' discs and the places' pins
/// are map annotations, which an overlay cannot go below, so a badge that would cover one steps
/// aside to the nearest free spot beside it (or is left out when there is none): a person or a
/// place is never hidden by the crowd. The badges are not touchable and not read by VoiceOver; the
/// legend describes them.
struct CrowdMapOverlay: View {
    let proxy: MapProxy
    let camera: LiveCamera
    let cells: [CrowdCellState]
    let obstacles: [CrowdObstacle]

    /// A badge is left out when this share of it would lie under a disc or a pin.
    private static let coveredShare: CGFloat = 0.25

    var body: some View {
        // Reading the camera makes this view follow every move of the map.
        _ = camera.camera
        return GeometryReader { geometry in
            let screen = CGRect(origin: .zero, size: geometry.size).insetBy(dx: -20, dy: -20)
            let icons = CrowdClusters.icons(cells, cellPoints: cellPoints()) { coordinate in
                point(of: coordinate).map(screen.contains) ?? false
            }
            let blocked = obstacles.compactMap { obstacle in
                proxy.convert(obstacle.coordinate, to: .local).map {
                    CGRect(x: $0.x - obstacle.size / 2, y: $0.y - obstacle.size / 2, width: obstacle.size, height: obstacle.size)
                }
            }
            ForEach(icons) { icon in
                if let point = point(of: icon.coordinate), let free = freeSpot(near: point, level: icon.level, blocked: blocked) {
                    CrowdBadge(level: icon.level)
                        .position(free)
                }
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

    /// The cell's own spot when nothing covers it, else the nearest of eight spots around it.
    private func freeSpot(near point: CGPoint, level: CrowdLevel, blocked: [CGRect]) -> CGPoint? {
        if !isCovered(point, level: level, by: blocked) { return point }
        let reach = (CrowdStyle.badgeSize(level) + FriendMarker.discSize) / 2 + 2
        let steps: [(CGFloat, CGFloat)] = [(1, -1), (-1, -1), (1, 1), (-1, 1), (1, 0), (-1, 0), (0, -1), (0, 1)]
        for (dx, dy) in steps {
            let length = hypot(dx, dy)
            let spot = CGPoint(x: point.x + dx / length * reach, y: point.y + dy / length * reach)
            if !isCovered(spot, level: level, by: blocked) { return spot }
        }
        return nil
    }

    private func isCovered(_ point: CGPoint, level: CrowdLevel, by blocked: [CGRect]) -> Bool {
        let side = CrowdStyle.badgeSize(level)
        let badge = CGRect(x: point.x - side / 2, y: point.y - side / 2, width: side, height: side)
        return blocked.contains { rect in
            let common = badge.intersection(rect)
            return !common.isNull && common.width * common.height >= badge.width * badge.height * Self.coveredShare
        }
    }
}
