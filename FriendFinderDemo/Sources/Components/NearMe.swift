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
    /// A move along an axis is taken over the one straight away from me when it is this much
    /// shorter, in points.
    static let axisAdvantage: CGFloat = 4

    struct Clearance: Equatable {
        /// Where to draw the marker's centre.
        let point: CGPoint
        /// True when the marker was moved, so a leader to `from` is due.
        let isDisplaced: Bool
        /// The unit direction the marker was moved in (from me toward it when it was not moved).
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
        func clear(_ point: CGPoint) -> Bool {
            let nearestX = min(max(point.x, blocked.minX), blocked.maxX)
            let nearestY = min(max(point.y, blocked.minY), blocked.maxY)
            return hypot(point.x - nearestX, point.y - nearestY) >= radius
        }
        let start = hypot(marker.x - me.x, marker.y - me.y)
        if start >= 0.5, clear(marker) {
            return Clearance(point: marker, isDisplaced: false, direction: unit)
        }
        // Straight away from me, as far as it takes.
        var distance = max(start, 0)
        func radial(_ distance: CGFloat) -> CGPoint {
            CGPoint(x: me.x + unit.dx * distance, y: me.y + unit.dy * distance)
        }
        while !clear(radial(distance)), distance < 200 { distance += 1 }
        var best = (point: radial(distance), travel: distance - start, direction: unit)
        // The least move is wanted: just far enough to stand clear, so the disc stays as near to
        // where she is as it can. Straight up, down, left or right of where she is can be shorter
        // than straight away from me (mostly when she is on my dot), and is taken when it saves a
        // few points.
        let axes: [CGVector] = [CGVector(dx: 0, dy: -1), CGVector(dx: 0, dy: 1), CGVector(dx: -1, dy: 0), CGVector(dx: 1, dy: 0)]
        for axis in axes {
            var travel: CGFloat = 0
            func moved(_ travel: CGFloat) -> CGPoint {
                CGPoint(x: marker.x + axis.dx * travel, y: marker.y + axis.dy * travel)
            }
            while !clear(moved(travel)), travel < 200 { travel += 1 }
            if travel + Self.axisAdvantage < best.travel {
                best = (moved(travel), travel, axis)
            }
        }
        return Clearance(point: best.point, isDisplaced: true, direction: best.direction)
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
