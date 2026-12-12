import Foundation
import Testing
@testable import FriendFinderKit

struct GeoTests {
    let origin = Coordinate(latitude: 44.4268, longitude: 26.1025)

    @Test func identicalPointsHaveZeroDistance() {
        #expect(Geo.distanceMeters(from: origin, to: origin) == 0)
    }

    @Test func bucharestToCluj() {
        let cluj = Coordinate(latitude: 46.7712, longitude: 23.6236)
        let d = Geo.distanceMeters(from: origin, to: cluj)
        #expect(abs(d - 324_000) < 1_000)
    }

    @Test func twentyMetersNorth() {
        let metersPerDegree = 6_371_008.8 * Double.pi / 180
        let north = Coordinate(latitude: origin.latitude + 20 / metersPerDegree, longitude: origin.longitude)
        #expect(abs(Geo.distanceMeters(from: origin, to: north) - 20) < 0.1)
        #expect(abs(Geo.bearingDegrees(from: origin, to: north)) < 0.5)
    }

    @Test func cardinalBearings() {
        let d = 0.001
        let east = Coordinate(latitude: origin.latitude, longitude: origin.longitude + d)
        let south = Coordinate(latitude: origin.latitude - d, longitude: origin.longitude)
        let west = Coordinate(latitude: origin.latitude, longitude: origin.longitude - d)
        #expect(abs(Geo.bearingDegrees(from: origin, to: east) - 90) < 0.5)
        #expect(abs(Geo.bearingDegrees(from: origin, to: south) - 180) < 0.5)
        #expect(abs(Geo.bearingDegrees(from: origin, to: west) - 270) < 0.5)
    }

    @Test func relativeAngleWraps() {
        #expect(Geo.relativeAngle(bearing: 350, heading: 10) == -20)
        #expect(Geo.relativeAngle(bearing: 10, heading: 350) == 20)
        #expect(Geo.relativeAngle(bearing: 180, heading: 0) == -180)
    }
}
