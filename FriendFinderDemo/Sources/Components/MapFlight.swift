import MapKit
import SwiftUI

/// How the map camera moves. Pure: points and cameras in, camera out, so a swiftc harness can test it.
///
/// Every move the app makes on its own (a tap on a friend or a place, "Eu", "Toți", the meeting
/// point, the 3D toggle) goes through here: one animation, one way to turn "show this area" into a
/// camera, so the camera always flies and never jumps, and keeps the pitch and the heading it had.
enum MapFlight {
    /// How long a flight takes, in seconds.
    static let duration = 0.9
    /// The animation of a flight: smooth, no bounce.
    static var animation: Animation { .smooth(duration: duration) }
    /// How steeply the 3D toggle looks down, in degrees from straight down.
    static let tiltPitch = 60.0
    /// A camera tilted more than this counts as "3D".
    static let tiltedThreshold = 10.0

    /// Camera distance per metre of ground shown, measured on this screen with the camera looking
    /// straight down: across the width of the map, and down the part of its height that nothing
    /// covers. Which one is the limit depends on the shape of the area.
    struct Ratios: Equatable {
        var width: Double
        var height: Double
    }

    /// The nearest and the farthest a flight goes, in metres from the ground.
    static let distanceRange = 90.0...60_000.0
    /// Two people farther apart than this are not shown together: the camera goes to the friend.
    static let pairSpanMeters = 1_500.0
    /// How much ground a lone friend gets, in metres across.
    static let aloneMeters = 360.0
    /// The smallest area a pair gets, in metres across, so two people side by side are not a close-up.
    static let minimumMeters = 160.0
    /// Room around the points, as a fraction of the box that holds them, on each side.
    static let padding = 0.2

    // MARK: Measuring

    /// The ratios a settled camera shows, or `nil` when it is tilted or the areas are empty (a
    /// tilted view shows a trapezoid, which says nothing about the straight-down ratio).
    static func ratios(camera: MapCamera, visible: MKMapRect, uncovered: MKMapRect) -> Ratios? {
        guard camera.pitch < 5 else { return nil }
        let perMeter = MKMapPointsPerMeterAtLatitude(camera.centerCoordinate.latitude)
        let width = visible.width / perMeter, height = uncovered.height / perMeter
        guard width > 1, height > 1, camera.distance > 1 else { return nil }
        return Ratios(width: camera.distance / width, height: camera.distance / height)
    }

    // MARK: Choosing the area

    /// The area to show for a friend or a place at `target`, with me at `me` when I am known: both,
    /// with a little room, while they are within `pairSpanMeters`; otherwise only `target`, at a
    /// distance where a few streets around it show.
    static func rect(showing target: MKMapPoint, with me: MKMapPoint?) -> MKMapRect {
        if let me {
            let perMeter = MKMapPointsPerMeterAtLatitude(target.coordinate.latitude)
            let apart = hypot(me.x - target.x, me.y - target.y) / perMeter
            if apart <= pairSpanMeters {
                let box = MKMapRect(origin: target, size: MKMapSize(width: 0, height: 0))
                    .union(MKMapRect(origin: me, size: MKMapSize(width: 0, height: 0)))
                let minimum = minimumMeters * perMeter
                let width = max(box.width, minimum), height = max(box.height, minimum)
                let centred = MKMapRect(x: box.midX - width / 2, y: box.midY - height / 2, width: width, height: height)
                return centred.insetBy(dx: -width * padding, dy: -height * padding)
            }
        }
        let side = aloneMeters * MKMapPointsPerMeterAtLatitude(target.coordinate.latitude)
        return MKMapRect(x: target.x - side / 2, y: target.y - side / 2, width: side, height: side)
    }

    // MARK: Building the camera

    /// The camera that shows `rect`, with the pitch and the heading of `current` (a flat, north-up
    /// camera when there is none). A tilted camera needs to be farther back to show the same
    /// ground, and a turned one too, since the area is measured along the screen's axes.
    static func camera(framing rect: MKMapRect, current: MapCamera?, ratios: Ratios) -> MapCamera {
        let center = MKMapPoint(x: rect.midX, y: rect.midY)
        let perMeter = MKMapPointsPerMeterAtLatitude(center.coordinate.latitude)
        let width = rect.width / perMeter, height = rect.height / perMeter
        let pitch = current?.pitch ?? 0
        let heading = current?.heading ?? 0
        let tilt = 1 + min(max(pitch, 0), 70) / 60 * 0.35
        let radians = heading * .pi / 180
        let turn = abs(cos(radians)) + abs(sin(radians))
        let fit = max(width * ratios.width, height * ratios.height) * tilt * turn
        return MapCamera(
            centerCoordinate: center.coordinate,
            distance: min(max(fit, distanceRange.lowerBound), distanceRange.upperBound),
            heading: heading,
            pitch: pitch
        )
    }

    // MARK: The 3D toggle

    /// True when the camera looks at the ground at an angle.
    static func isTilted(_ camera: MapCamera) -> Bool { camera.pitch > tiltedThreshold }

    /// The camera the 3D button goes to: the same centre, the same distance and the same heading
    /// (north stays up, or whatever heading mode is on); only the pitch changes, to `tiltPitch`
    /// when `tilted`, else to 0.
    static func tilting(_ camera: MapCamera, to tilted: Bool) -> MapCamera {
        MapCamera(
            centerCoordinate: camera.centerCoordinate,
            distance: camera.distance,
            heading: camera.heading,
            pitch: tilted ? tiltPitch : 0
        )
    }

    /// `tilting(_:to:)` the other way from how the camera looks now.
    static func toggledTilt(of camera: MapCamera) -> MapCamera { tilting(camera, to: !isTilted(camera)) }

    /// The camera a move starts from: the one the map has right now, so a press in the middle of
    /// a flight or a fling tilts where the map is and not where it last stopped; the last settled
    /// one only until the map has reported a live one.
    static func startCamera(live: MapCamera?, settled: MapCamera?) -> MapCamera? { live ?? settled }

    /// True when a camera that settled shows what the 3D button asked for (`tilted`). A settle
    /// that belongs to an earlier flight still has the old pitch and does not.
    static func settled(_ camera: MapCamera, satisfies tilted: Bool) -> Bool { isTilted(camera) == tilted }

    /// Numbers for the flights the 3D button starts, so a late answer about an earlier flight
    /// (a settle, a timeout) is told from the answer about the latest one.
    struct Tokens: Equatable {
        private(set) var latest = 0
        /// Starts a flight: the token that belongs to it.
        mutating func next() -> Int { latest += 1; return latest }
        /// True when `token` is the latest flight's.
        func isLatest(_ token: Int) -> Bool { token == latest }
    }

    // MARK: Telling the person from the app

    /// True when `camera` is somewhere other than where `settled` left it: the centre moved by more
    /// than a couple of metres or the distance changed by more than 2 %. A turn or a tilt alone
    /// does not count (the heading-up driver and the 3D button do those).
    static func hasMoved(_ camera: MapCamera, since settled: MapCamera) -> Bool {
        let from = MKMapPoint(settled.centerCoordinate), to = MKMapPoint(camera.centerCoordinate)
        let perMeter = MKMapPointsPerMeterAtLatitude(settled.centerCoordinate.latitude)
        let metres = hypot(from.x - to.x, from.y - to.y) / perMeter
        let scale = abs(camera.distance - settled.distance) / max(settled.distance, 1)
        return metres > 2 || scale > 0.02
    }
}
