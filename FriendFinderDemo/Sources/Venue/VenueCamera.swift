import FriendFinderKit
import MapKit
import SwiftUI

/// Where the map camera goes to show a whole venue in 3D.
enum VenueCamera {
    /// How steeply the camera looks down, in degrees from straight down.
    static let pitch = 55.0

    /// A tilted camera over the building, turned along its long axis so the building runs up the
    /// screen, and far enough back that all of it fits a portrait phone.
    static func camera(for plan: VenuePlan) -> MapCamera {
        let box = VenueGeometry.orientedBox(of: plan.outlineCoordinates)
        // Of the two directions along the axis, look the way that is nearer to north.
        var heading = box?.heading ?? 0
        if heading > 90 { heading -= 180 }
        if heading < 0 { heading += 360 }
        let length = box?.length ?? 80
        let width = box?.width ?? 60
        // The tilt hides part of the ground behind the nearest edge, and the panel covers the
        // bottom of the screen, so leave generous room.
        let distance = max(length * 4.2, width * 6, 260)
        return MapCamera(
            centerCoordinate: CLLocationCoordinate2D(latitude: plan.center.latitude, longitude: plan.center.longitude),
            distance: distance,
            heading: heading,
            pitch: pitch
        )
    }
}
