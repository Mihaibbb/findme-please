import FriendFinderKit
import MapKit
import SwiftUI

/// What the map camera keeps in view while the person has not moved the map themselves.
enum CameraTarget: Equatable {
    /// Me and every friend with a position.
    case all
    /// Me, at the current zoom.
    case me
    /// Me and one friend.
    case friend(FriendID)
}

/// Where to point the camera. Pure: map points in, map rectangle out.
enum MapFraming {
    /// The smallest area a fit shows, in metres across, so two people side by side are not a
    /// street-level close-up.
    static let minimumMeters = 160.0
    /// Room around the points, as a fraction of the box that holds them, on each side.
    static let padding = 0.2
    /// "Eu" without a zoom to keep: this many metres across.
    static let defaultMeMeters = 500.0

    static func point(_ coordinate: Coordinate) -> MKMapPoint {
        MKMapPoint(CLLocationCoordinate2D(latitude: coordinate.latitude, longitude: coordinate.longitude))
    }

    /// The coordinates a target is about.
    static func coordinates(for target: CameraTarget, me: SelfState, places: [FriendPlace]) -> [Coordinate] {
        let mine = me.coordinate.map { [$0] } ?? []
        switch target {
        case .all:
            return mine + places.compactMap(\.mapCoordinate)
        case .me:
            return mine
        case let .friend(id):
            return mine + places.filter { $0.id == id }.compactMap(\.mapCoordinate)
        }
    }

    /// The rectangle that shows `target`; `nil` when there is nothing to show yet. `current` is the
    /// rectangle on screen now, whose size "Eu" keeps.
    static func rect(for target: CameraTarget, me: SelfState, places: [FriendPlace], current: MKMapRect?) -> MKMapRect? {
        let points = coordinates(for: target, me: me, places: places).map(point)
        guard let first = points.first else { return nil }
        if target == .me {
            let size = current.map { $0.size } ?? square(meters: defaultMeMeters, at: first).size
            return MKMapRect(x: first.x - size.width / 2, y: first.y - size.height / 2, width: size.width, height: size.height)
        }
        var box = MKMapRect(origin: first, size: MKMapSize(width: 0, height: 0))
        for point in points.dropFirst() {
            box = box.union(MKMapRect(origin: point, size: MKMapSize(width: 0, height: 0)))
        }
        let minimum = square(meters: minimumMeters, at: MKMapPoint(x: box.midX, y: box.midY)).size.width
        let width = max(box.width, minimum)
        let height = max(box.height, minimum)
        let centred = MKMapRect(x: box.midX - width / 2, y: box.midY - height / 2, width: width, height: height)
        return centred.insetBy(dx: -width * padding, dy: -height * padding)
    }

    /// True when every coordinate of `target` lies inside `visible`.
    static func isShowing(_ target: CameraTarget, me: SelfState, places: [FriendPlace], in visible: MKMapRect) -> Bool {
        coordinates(for: target, me: me, places: places).allSatisfy { visible.contains(point($0)) }
    }

    private static func square(meters: Double, at center: MKMapPoint) -> MKMapRect {
        let side = meters * MKMapPointsPerMeterAtLatitude(center.coordinate.latitude)
        return MKMapRect(x: center.x - side / 2, y: center.y - side / 2, width: side, height: side)
    }
}

/// Apple Maps with me, my friends and a straight line to the selected one. North stays up (no
/// rotation, no tilt), like the radar, so the heading cone and directions read the same in both.
///
/// Privacy: the map only draws. It never asks MapKit for directions, addresses, search or
/// Look Around, and never shows MapKit's own location dot, because each of those sends a position
/// to a service or makes the app use location itself. Positions come from the package only.
struct FriendMapView: View {
    let me: SelfState
    let places: [FriendPlace]
    @Binding var selection: FriendID?
    @Binding var position: MapCameraPosition
    /// The person panned or zoomed.
    let onUserMovedCamera: () -> Void
    /// The camera settled; gives the rectangle now on screen.
    let onCameraSettled: (MKMapRect) -> Void

    /// A position is drawn with its accuracy circle only when it is this vague, in metres.
    private static let accuracyCircleThreshold = 15.0

    /// The camera while it moves, read only by the "me" overlay, so a pan redraws that alone.
    @State private var liveCamera = LiveCamera()

    var body: some View {
        MapReader { proxy in
            map
                .overlay {
                    // Me is drawn over the map rather than as an annotation: MapKit stacks
                    // annotations by latitude, and a friend just south of me would hide my dot.
                    if let mine = me.coordinate {
                        MeOverlay(proxy: proxy, camera: liveCamera, coordinate: Self.location(mine), heading: me.headingDegrees)
                    }
                }
        }
    }

    private var map: some View {
        Map(position: $position, interactionModes: [.pan, .zoom], selection: $selection) {
            if let line = selectedLine {
                // A straight line, not a walking route: a route would have to be asked from
                // Apple's servers with both positions, and no position leaves the phone in the clear.
                MapPolyline(coordinates: line.coordinates)
                    .stroke(.white.opacity(0.9), style: StrokeStyle(lineWidth: 8, lineCap: .round))
                MapPolyline(coordinates: line.coordinates)
                    .stroke(line.color, style: StrokeStyle(lineWidth: 4, lineCap: .butt, dash: [10, 7]))
            }
            ForEach(places.filter { $0.mapCoordinate != nil }) { place in
                if let coordinate = place.mapCoordinate {
                    if let accuracy = place.friend.accuracyMeters, accuracy > Self.accuracyCircleThreshold {
                        MapCircle(center: Self.location(coordinate), radius: accuracy)
                            .foregroundStyle(place.color.opacity(0.12))
                            .stroke(place.color.opacity(0.45), lineWidth: 1)
                    }
                    Annotation(place.name, coordinate: Self.location(coordinate), anchor: .center) {
                        FriendMarker(place: place, isSelected: selection == place.id, heading: me.headingDegrees)
                    }
                    .annotationTitles(.hidden)
                    .tag(place.id)
                }
            }
            if let mine = me.coordinate {
                if let accuracy = me.accuracyMeters, accuracy > Self.accuracyCircleThreshold {
                    MapCircle(center: Self.location(mine), radius: accuracy)
                        .foregroundStyle(.blue.opacity(0.12))
                        .stroke(.blue.opacity(0.4), lineWidth: 1)
                }
            }
        }
        .mapStyle(.standard(emphasis: .muted, pointsOfInterest: .excludingAll))
        .mapControls { MapScaleView() }
        .onMapCameraChange(frequency: .onEnd) { context in onCameraSettled(context.rect) }
        .onMapCameraChange(frequency: .continuous) { context in liveCamera.camera = context.camera }
        .onChange(of: position.positionedByUser) { _, byUser in
            if byUser { onUserMovedCamera() }
        }
    }

    private var selectedLine: (coordinates: [CLLocationCoordinate2D], color: Color)? {
        guard let id = selection, let mine = me.coordinate,
              let place = places.first(where: { $0.id == id }), let target = place.mapCoordinate else { return nil }
        return ([Self.location(mine), Self.location(target)], place.color)
    }

    private static func location(_ coordinate: Coordinate) -> CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: coordinate.latitude, longitude: coordinate.longitude)
    }
}

/// The latest camera, observed only by `MeOverlay`.
@MainActor @Observable
private final class LiveCamera {
    var camera: MapCamera?
}

/// My marker, placed over the map where my coordinate is on screen.
private struct MeOverlay: View {
    let proxy: MapProxy
    let camera: LiveCamera
    let coordinate: CLLocationCoordinate2D
    let heading: Double?

    var body: some View {
        // Reading the camera makes this view follow every move of the map.
        _ = camera.camera
        return GeometryReader { _ in
            if let point = proxy.convert(coordinate, to: .local) {
                MeMarker(heading: heading)
                    .position(point)
            }
        }
        .allowsHitTesting(false)
    }
}

private struct FriendMapPreview: View {
    @State private var model = AppModel(finder: DemoFriendFinder(name: "Mihai", inGroup: true, scene: .downtown))
    @State private var position = MapCameraPosition.region(MKCoordinateRegion(
        center: CLLocationCoordinate2D(latitude: 44.4355, longitude: 26.1025),
        latitudinalMeters: 2400, longitudinalMeters: 2400
    ))

    var body: some View {
        FriendMapView(
            me: model.me,
            places: FriendPlaces.make(friends: model.friends, me: model.me),
            selection: $model.selectedFriend,
            position: $position,
            onUserMovedCamera: {},
            onCameraSettled: { _ in }
        )
    }
}

#Preview("Hartă") {
    FriendMapPreview()
}
