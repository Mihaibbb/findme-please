import CoreGraphics
import Foundation
import FriendFinderKit

/// The radar's projection and scale. Pure: no view, no state, so it can be reasoned about alone.
///
/// The radar is north up with me in the centre. A friend at `distance` metres and `bearing`
/// degrees (clockwise from north) sits `radialFraction(distance:scale:)` of the radius away from
/// the centre, in the direction of the bearing.
enum RadarGeometry {
    /// The distances the outer ring may stand for, in metres.
    static let ladder: [Double] = [10, 25, 50, 100, 250, 500, 1000, 2500, 5000, 10000]
    /// 100 m, used when no friend has a position.
    static let defaultScaleIndex = 3
    /// The farthest friend sits at most at this fraction of the radius, so its marker is not on the ring.
    static let fitFraction = 0.95

    /// Distance and bearing from me to a friend.
    static func polar(from me: Coordinate, to friend: Coordinate) -> (distance: Double, bearing: Double) {
        (Geo.distanceMeters(from: me, to: friend), Geo.bearingDegrees(from: me, to: friend))
    }

    /// How far out a distance is drawn, 0 at the centre and 1 on the outer ring. A square root,
    /// not a straight proportion: it gives the nearby friends, the ones being looked for, room to
    /// be told apart, while the labelled rings keep every distance readable.
    static func radialFraction(distance: Double, scale: Double) -> Double {
        guard scale > 0 else { return 0 }
        return min(1, max(0, distance / scale)).squareRoot()
    }

    /// Index in `ladder` of the smallest scale that holds `farthest` within `fitFraction` of the
    /// radius. The default scale when there is nobody to fit; the last step when nothing holds it.
    static func scaleIndex(fitting farthest: Double?) -> Int {
        guard let farthest else { return defaultScaleIndex }
        return ladder.firstIndex { farthest <= $0 * fitFraction } ?? ladder.count - 1
    }

    /// The ladder index after a pinch that scaled the view by `magnification`, starting at `index`.
    /// Spreading the fingers (more than 1) zooms in, to a smaller distance. One step per 1.6x.
    static func scaleIndex(afterPinch magnification: CGFloat, from index: Int) -> Int {
        guard magnification > 0 else { return index }
        let steps = Int((log(Double(magnification)) / log(1.6)).rounded())
        return min(max(index - steps, 0), ladder.count - 1)
    }

    /// The rings to draw for an outer ring of `scale` metres, innermost first: up to three
    /// ladder steps ending at `scale`, or half and all of it at the bottom of the ladder.
    static func rings(scale: Double) -> [Double] {
        let steps = ladder.filter { $0 <= scale }.suffix(3)
        return steps.count >= 2 ? Array(steps) : [scale / 2, scale]
    }

    /// Where a friend is drawn: the point in a view whose radar circle has `radius` and `center`.
    /// A friend beyond the outer ring is drawn on the ring, with `isBeyond` set.
    static func point(
        distance: Double, bearing: Double, scale: Double, radius: CGFloat, center: CGPoint
    ) -> (point: CGPoint, isBeyond: Bool) {
        let isBeyond = distance > scale
        let fraction = radialFraction(distance: distance, scale: scale)
        let r = Double(radius) * fraction
        let radians = bearing * .pi / 180
        let point = CGPoint(x: Double(center.x) + r * sin(radians), y: Double(center.y) - r * cos(radians))
        return (point, isBeyond)
    }

    /// The radius of the radar circle in a view of `size`, leaving `margin` for labels on each side.
    static func radius(in size: CGSize, margin: CGFloat) -> CGFloat {
        max(0, min(size.width, size.height) / 2 - margin)
    }
}
