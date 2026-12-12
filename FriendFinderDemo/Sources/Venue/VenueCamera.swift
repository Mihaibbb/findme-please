import FriendFinderKit
import MapKit
import SwiftUI

/// Where the map camera goes to show a whole venue in 3D.
enum VenueCamera {
    /// How steeply the camera looks down, in degrees from straight down.
    static let pitch = 55.0

    /// A tilted camera over the building, far enough back that all of it fits a portrait phone.
    /// North stays up: the map is built on that (the heading cone on the pins is drawn for a
    /// north-up map), so the tilt is the only thing that changes.
    static func camera(for plan: VenuePlan) -> MapCamera {
        let (east, north) = VenueGeometry.extent(of: plan.outlineCoordinates)
        // The tilt hides part of the ground behind the nearest edge, and the panel covers the
        // bottom of the screen, so leave generous room.
        let distance = max(max(east, north) * 3.4, 260)
        return MapCamera(
            centerCoordinate: CLLocationCoordinate2D(latitude: plan.center.latitude, longitude: plan.center.longitude),
            distance: distance,
            heading: 0,
            pitch: pitch
        )
    }
}
