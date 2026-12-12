import SwiftUI

/// Keeps a marker that is very near me from hiding under my dot and my "Tu". Pure: points in,
/// point out.
///
/// A friend 40 m away at the default framing lands within a few points of my dot. Rather than draw
/// her under me, her disc is moved straight away from me, along the line that joins us, just far
/// enough to stand clear of the dot and the "Tu" (`MeMarker.occupiedRect`), and a thin leader
/// runs from where she really is to her disc. Her name label follows the disc, so it stays
/// attached to it.
enum NearMe {
    /// Room kept between the disc and what I cover, in points.
    static let gap: CGFloat = 3

    struct Clearance: Equatable {
        /// Where to draw the marker's centre.
        let point: CGPoint
        /// True when the marker was moved, so a leader to `from` is due.
        let isDisplaced: Bool
        /// The unit direction from me toward the marker.
        let direction: CGVector
    }

    /// - Parameters:
    ///   - marker: where the marker really is, on screen.
    ///   - me: where my dot is.
    ///   - radius: half of what the marker covers.
    ///   - fallbackBearing: the way to move it when it is exactly on me, degrees clockwise from up.
    static func cleared(marker: CGPoint, me: CGPoint, radius: CGFloat, fallbackBearing: Double = 45) -> Clearance {
        var dx = marker.x - me.x
        var dy = marker.y - me.y
        var length = hypot(dx, dy)
        if length < 0.5 {
            let radians = fallbackBearing * .pi / 180
            dx = CGFloat(sin(radians))
            dy = CGFloat(-cos(radians))
            length = 1
        }
        let unit = CGVector(dx: dx / length, dy: dy / length)
        let blocked = MeMarker.occupiedRect(center: me).insetBy(dx: -gap, dy: -gap)
        let start = hypot(marker.x - me.x, marker.y - me.y)
        func clear(at distance: CGFloat) -> Bool {
            let x = me.x + unit.dx * distance
            let y = me.y + unit.dy * distance
            let nearestX = min(max(x, blocked.minX), blocked.maxX)
            let nearestY = min(max(y, blocked.minY), blocked.maxY)
            return hypot(x - nearestX, y - nearestY) >= radius
        }
        if start >= 0.5, clear(at: start) {
            return Clearance(point: marker, isDisplaced: false, direction: unit)
        }
        var distance = max(start, 0)
        while !clear(at: distance), distance < 200 { distance += 1 }
        return Clearance(
            point: CGPoint(x: me.x + unit.dx * distance, y: me.y + unit.dy * distance),
            isDisplaced: true, direction: unit
        )
    }
}

/// The thin line from where a displaced friend really is to the edge of her disc.
struct NearMeLeader: View {
    let from: CGPoint
    let clearance: NearMe.Clearance
    let color: Color
    /// The disc's radius, so the line stops at its edge.
    let discRadius: CGFloat

    var body: some View {
        let end = CGPoint(
            x: clearance.point.x - clearance.direction.dx * discRadius,
            y: clearance.point.y - clearance.direction.dy * discRadius
        )
        Path { path in
            path.move(to: from)
            path.addLine(to: end)
        }
        .stroke(color, style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
        .shadow(color: .white.opacity(0.8), radius: 1)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
