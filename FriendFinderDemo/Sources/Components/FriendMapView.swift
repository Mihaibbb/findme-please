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
    /// Me and one place.
    case place(String)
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
    static func coordinates(for target: CameraTarget, me: SelfState, places: [FriendPlace], spots: [PlaceSpot] = []) -> [Coordinate] {
        let mine = me.coordinate.map { [$0] } ?? []
        switch target {
        case .all:
            return mine + places.compactMap(\.mapCoordinate)
        case .me:
            return mine
        case let .friend(id):
            return mine + places.filter { $0.id == id }.compactMap(\.mapCoordinate)
        case let .place(id):
            return mine + spots.filter { $0.id == id }.map(\.place.coordinate)
        }
    }

    /// The rectangle that shows `target`; `nil` when there is nothing to show yet. `current` is the
    /// rectangle on screen now, whose size "Eu" keeps.
    static func rect(
        for target: CameraTarget, me: SelfState, places: [FriendPlace], spots: [PlaceSpot] = [], current: MKMapRect?
    ) -> MKMapRect? {
        let points = coordinates(for: target, me: me, places: places, spots: spots).map(point)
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

    /// True when `target` has a position to frame; a paused or position-less friend has none.
    static func canFrame(_ target: CameraTarget, places: [FriendPlace], spots: [PlaceSpot]) -> Bool {
        switch target {
        case .all, .me: true
        case let .friend(id): places.first { $0.id == id }?.mapCoordinate != nil
        case let .place(id): spots.contains { $0.id == id }
        }
    }

    /// True when every coordinate of `target` lies inside `visible`.
    static func isShowing(
        _ target: CameraTarget, me: SelfState, places: [FriendPlace], spots: [PlaceSpot] = [], in visible: MKMapRect
    ) -> Bool {
        coordinates(for: target, me: me, places: places, spots: spots).allSatisfy { visible.contains(point($0)) }
    }

    /// The part of `rect` (the whole map view) that the bars, the card and the panel do not
    /// cover, given the map's safe-area insets and its height inside them, in points.
    static func uncovered(_ rect: MKMapRect, top: CGFloat, bottom: CGFloat, innerHeight: CGFloat) -> MKMapRect {
        let full = Double(innerHeight + top + bottom)
        guard full > 0, innerHeight > 0 else { return rect }
        let topShare = Double(top) / full
        let keptShare = Double(innerHeight) / full
        return MKMapRect(x: rect.minX, y: rect.minY + rect.height * topShare, width: rect.width, height: rect.height * keptShare)
    }

    private static func square(meters: Double, at center: MKMapPoint) -> MKMapRect {
        let side = meters * MKMapPointsPerMeterAtLatitude(center.coordinate.latitude)
        return MKMapRect(x: center.x - side / 2, y: center.y - side / 2, width: side, height: side)
    }
}

/// Apple Maps with the crowd layer, the organizer's places, my friends, me, and a straight line to
/// what is selected. North stays up (no rotation, no tilt), like the radar, so the heading cone and
/// directions read the same in both.
///
/// Layers, bottom to top: crowd cells, the line, friends' discs and place pins (MapKit
/// annotations), every name label, then my dot and "Tu". The labels are drawn over the map, not as
/// annotations, so no disc can cover a name; they are laid out around my dot (`NameLabelLayout`),
/// and my marker is drawn last, so I can always find myself.
///
/// Privacy: the map only draws. It never asks MapKit for directions, addresses, search or
/// Look Around, and never shows MapKit's own location dot, because each of those sends a position
/// to a service or makes the app use location itself. Positions come from the package only.
struct FriendMapView: View {
    let me: SelfState
    let heading: HeadingState
    let places: [FriendPlace]
    let spots: [PlaceSpot]
    /// Cells to draw, already without the quiet ones; empty hides the layer.
    let crowdCells: [CrowdCellState]
    let selection: MapSelection?
    let onSelect: (MapSelection?) -> Void
    @Binding var position: MapCameraPosition
    /// The person panned or zoomed.
    let onUserMovedCamera: () -> Void
    /// The camera settled; gives the rectangle on screen that nothing covers.
    let onCameraSettled: (MKMapRect) -> Void

    /// A position is drawn with its accuracy circle only when it is this vague, in metres.
    private static let accuracyCircleThreshold = 15.0

    /// The camera while it moves, read only by the overlays, so a pan redraws those alone.
    @State private var liveCamera = LiveCamera()
    @State private var insets = EdgeInsets()
    @State private var innerHeight: CGFloat = 0

    var body: some View {
        MapReader { proxy in
            map
                .overlay {
                    LabelOverlay(
                        proxy: proxy, camera: liveCamera, labels: labels,
                        me: me.coordinate.map(Self.location), markers: markers
                    )
                }
                .overlay {
                    // Me is drawn over the map rather than as an annotation: MapKit stacks
                    // annotations by latitude, and a friend just south of me would hide my dot.
                    // Last of all, so no name label covers me either.
                    if let mine = me.coordinate {
                        MeOverlay(proxy: proxy, camera: liveCamera, coordinate: Self.location(mine), heading: heading)
                    }
                }
        }
        .onGeometryChange(for: EdgeInsets.self) { $0.safeAreaInsets } action: { insets = $0 }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { innerHeight = $0 }
    }

    private var map: some View {
        Map(position: $position, interactionModes: [.pan, .zoom], selection: Binding(get: { selection }, set: { onSelect($0) })) {
            ForEach(crowdCells) { state in
                MapPolygon(coordinates: state.cell.corners.map(Self.location))
                    .foregroundStyle(CrowdStyle.color(state.level).opacity(CrowdStyle.fillOpacity(state.level)))
            }
            if let line = selectedLine {
                // A straight line, not a walking route: a route would have to be asked from
                // Apple's servers with both positions, and no position leaves the phone in the clear.
                MapPolyline(coordinates: line.coordinates)
                    .stroke(.white.opacity(0.9), style: StrokeStyle(lineWidth: 8, lineCap: .round))
                MapPolyline(coordinates: line.coordinates)
                    .stroke(line.color, style: StrokeStyle(lineWidth: 4, lineCap: .butt, dash: [10, 7]))
            }
            ForEach(spots) { spot in
                Annotation(spot.place.name, coordinate: Self.location(spot.place.coordinate), anchor: .center) {
                    PlacePin(spot: spot, isSelected: selection == .place(spot.id), heading: heading)
                }
                .annotationTitles(.hidden)
                .tag(MapSelection.place(spot.id))
            }
            ForEach(places.filter { $0.mapCoordinate != nil }) { place in
                if let coordinate = place.mapCoordinate {
                    if let accuracy = place.friend.accuracyMeters, accuracy > Self.accuracyCircleThreshold {
                        MapCircle(center: Self.location(coordinate), radius: accuracy)
                            .foregroundStyle(place.color.opacity(0.12))
                            .stroke(place.color.opacity(0.45), lineWidth: 1)
                    }
                    Annotation(place.name, coordinate: Self.location(coordinate), anchor: .center) {
                        FriendMarker(place: place, isSelected: selection == .friend(place.id), heading: heading)
                    }
                    .annotationTitles(.hidden)
                    .tag(MapSelection.friend(place.id))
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
        .onMapCameraChange(frequency: .onEnd) { context in
            onCameraSettled(MapFraming.uncovered(context.rect, top: insets.top, bottom: insets.bottom, innerHeight: innerHeight))
        }
        .onMapCameraChange(frequency: .continuous) { context in liveCamera.camera = context.camera }
        .onChange(of: position.positionedByUser) { _, byUser in
            if byUser { onUserMovedCamera() }
        }
    }

    /// Every friend's name, and the selected place's, for the label layer.
    private var labels: [MapLabel] {
        var result = places.compactMap { place -> MapLabel? in
            guard let coordinate = place.mapCoordinate else { return nil }
            return MapLabel(
                id: .friend(place.id), coordinate: Self.location(coordinate), offset: FriendMarker.labelOffset,
                isSelected: selection == .friend(place.id),
                content: AnyView(FriendNameLabel(place: place, isSelected: selection == .friend(place.id)))
            )
        }
        if case let .place(id) = selection, let spot = spots.first(where: { $0.id == id }) {
            result.append(MapLabel(
                id: .place(id), coordinate: Self.location(spot.place.coordinate), offset: PlacePin.labelOffset,
                isSelected: true,
                content: AnyView(PlaceNameLabel(spot: spot))
            ))
        }
        // The selected one last, so its name is on top of the others.
        return result.sorted { ($0.isSelected ? 1 : 0) < ($1.isSelected ? 1 : 0) }
    }

    /// Every disc and pin, which the labels keep off when they can.
    private var markers: [LabelMarker] {
        places.compactMap { place in
            place.mapCoordinate.map { LabelMarker(coordinate: Self.location($0), size: FriendMarker.footprint) }
        } + spots.map { LabelMarker(coordinate: Self.location($0.place.coordinate), size: PlacePin.footprint) }
    }

    private var selectedLine: (coordinates: [CLLocationCoordinate2D], color: Color)? {
        guard let selection, let mine = me.coordinate else { return nil }
        switch selection {
        case let .friend(id):
            guard let place = places.first(where: { $0.id == id }), let target = place.mapCoordinate else { return nil }
            return ([Self.location(mine), Self.location(target)], place.currentColor(at: Date()))
        case let .place(id):
            guard let spot = spots.first(where: { $0.id == id }) else { return nil }
            return ([Self.location(mine), Self.location(spot.place.coordinate)], spot.color)
        }
    }

    fileprivate static func location(_ coordinate: Coordinate) -> CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: coordinate.latitude, longitude: coordinate.longitude)
    }
}

/// The latest camera, observed only by the overlays.
@MainActor @Observable
private final class LiveCamera {
    var camera: MapCamera?
}

/// My marker, placed over the map where my coordinate is on screen.
private struct MeOverlay: View {
    let proxy: MapProxy
    let camera: LiveCamera
    let coordinate: CLLocationCoordinate2D
    let heading: HeadingState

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

/// A name drawn by its marker, in the label layer.
private struct MapLabel: Identifiable {
    let id: MapSelection
    let coordinate: CLLocationCoordinate2D
    /// From the marker's centre to the nearest edge of the label, in points.
    let offset: CGFloat
    /// The selected friend's or place's name: placed first and drawn last.
    let isSelected: Bool
    let content: AnyView
}

/// A disc or a pin, as an obstacle for the labels.
private struct LabelMarker {
    let coordinate: CLLocationCoordinate2D
    let size: CGFloat
}

/// The names, over the map, each by its marker and never on my dot or "Tu".
private struct LabelOverlay: View {
    let proxy: MapProxy
    let camera: LiveCamera
    let labels: [MapLabel]
    let me: CLLocationCoordinate2D?
    let markers: [LabelMarker]

    var body: some View {
        // Reading the camera makes this view follow every move of the map.
        _ = camera.camera
        // The proxy converts reliably only once the map has its geometry, so inside the reader.
        return GeometryReader { _ in
            let mePoint = me.flatMap { proxy.convert($0, to: .local) }
            let markerRects = markers.compactMap { marker in
                proxy.convert(marker.coordinate, to: .local).map {
                    CGRect(x: $0.x - marker.size / 2, y: $0.y - marker.size / 2, width: marker.size, height: marker.size)
                }
            }
            NameLabelLayout(me: mePoint, markers: markerRects) {
                ForEach(labels) { label in
                    if let point = proxy.convert(label.coordinate, to: .local) {
                        label.content
                            .labelAnchor(point, gap: label.offset, isPriority: label.isSelected)
                    }
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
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
            heading: model.heading,
            places: FriendPlaces.make(friends: model.friends, me: model.me),
            spots: PlaceSpot.make(model.venue, me: model.me),
            crowdCells: CrowdStyle.drawnCells(model.crowd),
            selection: model.selection,
            onSelect: { model.select($0) },
            position: $position,
            onUserMovedCamera: {},
            onCameraSettled: { _ in }
        )
    }
}

#Preview("Hartă") {
    FriendMapPreview()
}
