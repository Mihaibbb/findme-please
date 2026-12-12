import Foundation

/// Pure geographic helpers.
public enum Geo {
    private static let earthRadius = 6_371_008.8

    /// Great-circle distance in meters (haversine, mean Earth radius 6_371_008.8 m).
    public static func distanceMeters(from: Coordinate, to: Coordinate) -> Double {
        let lat1 = from.latitude * .pi / 180
        let lat2 = to.latitude * .pi / 180
        let dLat = lat2 - lat1
        let dLon = (to.longitude - from.longitude) * .pi / 180
        let a = sin(dLat / 2) * sin(dLat / 2) + cos(lat1) * cos(lat2) * sin(dLon / 2) * sin(dLon / 2)
        return 2 * earthRadius * asin(min(1, sqrt(a)))
    }

    /// Initial bearing from `from` to `to`, in degrees clockwise from true north, 0..<360.
    public static func bearingDegrees(from: Coordinate, to: Coordinate) -> Double {
        let lat1 = from.latitude * .pi / 180
        let lat2 = to.latitude * .pi / 180
        let dLon = (to.longitude - from.longitude) * .pi / 180
        let y = sin(dLon) * cos(lat2)
        let x = cos(lat1) * sin(lat2) - sin(lat1) * cos(lat2) * cos(dLon)
        var degrees = atan2(y, x) * 180 / .pi
        degrees = degrees.truncatingRemainder(dividingBy: 360)
        if degrees < 0 { degrees += 360 }
        // Guard against -1e-15 rounding up to exactly 360.
        return degrees >= 360 ? 0 : degrees
    }

    /// `bearing - heading`, normalised to -180..<180. A compass arrow rotates by this angle.
    public static func relativeAngle(bearing: Double, heading: Double) -> Double {
        var angle = (bearing - heading).truncatingRemainder(dividingBy: 360)
        if angle >= 180 { angle -= 360 }
        if angle < -180 { angle += 360 }
        return angle
    }
}
