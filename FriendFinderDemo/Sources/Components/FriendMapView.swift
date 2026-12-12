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
    /// The map turns with the phone's heading instead of keeping north up.
    var headingUp = false
    let onSelect: (MapSelection?) -> Void
    @Binding var position: MapCameraPosition
    /// The person panned or zoomed.
    let onUserMovedCamera: () -> Void
    /// The camera settled; gives the rectangle on screen that nothing covers.
    let onCameraSettled: (MKMapRect) -> Void

    /// A position is drawn with its accuracy circle only when it is this vague, in metres.
    private static let accuracyCircleThreshold = 15.0

    /// The camera while it moves, read only by the overlays, so a pan redraws those alone.
    @Environment(\.colorScheme) private var colorScheme
    @State private var liveCamera = LiveCamera()
    /// The crowd's rings, made when the cells or the colour scheme change and not at every
    /// redraw of the map (a heading-up turn redraws it several times a second).
    @State private var blobs: [CrowdBlob] = []
    @State private var insets = EdgeInsets()
    @State private var innerHeight: CGFloat = 0
    @Environment(\.meetingCenter) private var meeting

    var body: some View {
        MapReader { proxy in
            map(proxy: proxy)
                .meetingPointLongPress(proxy: proxy)
                .overlay {
                    LabelOverlay(
                        proxy: proxy, camera: liveCamera, labels: labels,
                        me: me.coordinate.map(Self.location), markers: markers,
                        friends: nearMeFriends, selection: selection
                    )
                }
                .overlay {
                    // Friends whose discs overlap are one bubble with their number.
                    ClusterOverlay(
                        proxy: proxy, camera: liveCamera, me: me.coordinate.map(Self.location),
                        friends: nearMeFriends, selection: selection, onTap: expandCluster
                    )
                }
                .overlay {
                    // A friend next to me is drawn here, moved clear of my dot and my "Tu".
                    NearMeOverlay(
                        proxy: proxy, camera: liveCamera, me: me.coordinate.map(Self.location),
                        friends: nearMeFriends, selection: selection, onSelect: onSelect, heading: heading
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
                .overlay {
                    if let placer = meeting?.placer, placer.isPlacing {
                        MeetingPinOverlay(placer: placer)
                    }
                }
                .overlay {
                    HeadingUpDriver(heading: heading, isOn: headingUp, camera: liveCamera) { position = .camera($0) }
                }
        }
        .onChange(of: crowdCells, initial: true) { blobs = CrowdBlob.make(crowdCells, strength: blobStrength) }
        .onChange(of: colorScheme) { blobs = CrowdBlob.make(crowdCells, strength: blobStrength) }
        .onGeometryChange(for: EdgeInsets.self) { $0.safeAreaInsets } action: { insets = $0 }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { innerHeight = $0 }
    }

    private var blobStrength: Double { colorScheme == .dark ? 1.35 : 1 }

    private func map(proxy: MapProxy) -> some View {
        Map(position: $position, interactionModes: [.pan, .zoom], selection: Binding(get: { selection }, set: { onSelect($0) })) {
            VenueMapContent(level: VenueZoom.shared.level, avoiding: places.compactMap(\.mapCoordinate) + (me.coordinate.map { [$0] } ?? []))
            ForEach(blobs) { blob in
                MapCircle(center: blob.center, radius: blob.radius)
                    .foregroundStyle(CrowdStyle.color(blob.level).opacity(blob.opacity))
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
            MeetingPointMapContent(
                point: meeting?.point, isSelected: meeting?.isSelected ?? false, me: me.coordinate,
                onTap: { meeting?.select() }
            )
            ForEach(places.filter { $0.mapCoordinate != nil }) { place in
                if let coordinate = place.mapCoordinate {
                    if selection == .friend(place.id),
                       let accuracy = place.friend.accuracyMeters, accuracy > Self.accuracyCircleThreshold {
                        MapCircle(center: Self.location(coordinate), radius: accuracy)
                            .foregroundStyle(place.color.opacity(0.12))
                            .stroke(place.color.opacity(0.45), lineWidth: 1)
                    }
                    Annotation(place.name, coordinate: Self.location(coordinate), anchor: .center) {
                        // Invisible while `NearMeOverlay` draws her disc clear of my dot.
                        MapFriendDisc(
                            proxy: proxy, camera: liveCamera, me: me.coordinate.map(Self.location),
                            coordinate: Self.location(coordinate), place: place,
                            isSelected: selection == .friend(place.id), heading: heading,
                            friends: nearMeFriends, selection: selection
                        )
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
        .mapStyle(.standard(elevation: VenueZoom.shared.elevation, emphasis: .muted, pointsOfInterest: .excludingAll))
        .mapControls { MapScaleView() }
        .onMapCameraChange(frequency: .onEnd) { context in
            VenueZoom.shared.update(context)
            meeting?.placer.cameraSettled(at: context.camera.centerCoordinate)
            onCameraSettled(MapFraming.uncovered(context.rect, top: insets.top, bottom: insets.bottom, innerHeight: innerHeight))
        }
        .onMapCameraChange(frequency: .continuous) { context in
            liveCamera.camera = context.camera
            meeting?.placer.cameraMoved(to: context.camera.centerCoordinate)
        }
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
                clearsMe: true, isSelected: selection == .friend(place.id),
                content: AnyView(FriendNameLabel(place: place, isSelected: selection == .friend(place.id)))
            )
        }
        if case let .place(id) = selection, let spot = spots.first(where: { $0.id == id }) {
            result.append(MapLabel(
                id: .place(id), coordinate: Self.location(spot.place.coordinate), offset: PlacePin.labelOffset,
                clearsMe: false, isSelected: true,
                content: AnyView(PlaceNameLabel(spot: spot))
            ))
        }
        // The selected one last, so its name is on top of the others.
        return result.sorted { ($0.isSelected ? 1 : 0) < ($1.isSelected ? 1 : 0) }
    }

    /// Every disc and pin, which the labels keep off when they can.
    private var markers: [LabelMarker] {
        places.compactMap { place in
            place.mapCoordinate.map { LabelMarker(coordinate: Self.location($0), size: FriendMarker.footprint, clearsMe: true, friend: place.id) }
        } + spots.map { LabelMarker(coordinate: Self.location($0.place.coordinate), size: PlacePin.footprint, clearsMe: false, friend: nil) }
    }

    private var nearMeFriends: [NearMeFriend] {
        places.compactMap { place in
            place.mapCoordinate.map { NearMeFriend(place: place, coordinate: Self.location($0)) }
        }
    }

    /// A tap on a bubble: zoom to the friends in it so they come apart; when they stand too close
    /// for a zoom to part them, open the nearest one, which then leaves the bubble.
    private func expandCluster(_ members: [FriendID]) {
        let points = members.compactMap { id in
            places.first { $0.id == id }?.mapCoordinate.map(MapFraming.point)
        }
        guard let first = points.first else { return }
        var box = MKMapRect(origin: first, size: MKMapSize(width: 0, height: 0))
        for point in points.dropFirst() { box = box.union(MKMapRect(origin: point, size: MKMapSize(width: 0, height: 0))) }
        let perMeter = MKMapPointsPerMeterAtLatitude(first.coordinate.latitude)
        let spanMeters = max(box.width, box.height) / perMeter
        if spanMeters < 12 {
            onSelect(.friend(members[0]))
            return
        }
        let side = max(max(box.width, box.height) * 2, 60 * perMeter)
        let rect = MKMapRect(x: box.midX - side / 2, y: box.midY - side / 2, width: side, height: side)
        onUserMovedCamera()
        withAnimation(.easeInOut(duration: 0.5)) { position = .rect(rect) }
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

/// Turns the camera with the phone's heading while heading-up is on, and back to north when it is
/// turned off. Reads the heading itself, so a turn redraws this view alone and not the map.
///
/// A turn moves the camera, which redraws the map, so turns are spaced `interval` apart (a
/// turn that comes too soon is made when the time is up), and a camera that lost the heading
/// (framing a friend sets a north-up rectangle) is turned back at once.
private struct HeadingUpDriver: View {
    let heading: HeadingState
    let isOn: Bool
    let camera: LiveCamera
    let apply: (MapCamera) -> Void

    /// Smaller turns than this are not worth a camera update.
    private static let tolerance = 2.0
    /// The shortest time between two camera updates: the length of one turn's animation.
    private static let interval: TimeInterval = 0.25

    @State private var lastTurn = Date.distantPast
    @State private var pending: Task<Void, Never>?

    var body: some View {
        let degrees = heading.degrees
        return Color.clear
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onChange(of: degrees) { turn() }
            .onChange(of: isOn) { turn() }
            .onChange(of: camera.camera?.heading) { turn() }
            .onDisappear { pending?.cancel() }
    }

    private func turn() {
        guard let current = camera.camera else { return }
        let target: Double
        if isOn {
            // Without a heading the map stays where it is; the button turns itself off.
            guard let degrees = heading.degrees else { return }
            target = degrees
        } else {
            target = 0
        }
        var difference = (target - current.heading).truncatingRemainder(dividingBy: 360)
        if difference > 180 { difference -= 360 }
        if difference < -180 { difference += 360 }
        guard abs(difference) >= Self.tolerance else { return }
        let wait = Self.interval - Date().timeIntervalSince(lastTurn)
        if wait > 0 {
            guard pending == nil else { return }
            pending = Task {
                try? await Task.sleep(for: .seconds(wait))
                guard !Task.isCancelled else { return }
                pending = nil
                turn()
            }
            return
        }
        lastTurn = Date()
        withAnimation(.linear(duration: Self.interval)) {
            apply(MapCamera(centerCoordinate: current.centerCoordinate, distance: current.distance, heading: target, pitch: current.pitch))
        }
    }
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
                MeMarker(heading: heading, mapRotation: camera.camera?.heading ?? 0)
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
    /// True for a friend, whose disc is moved clear of my dot (`NearMeOverlay`): the label follows it.
    let clearsMe: Bool
    /// The selected friend's or place's name: placed first and drawn last.
    let isSelected: Bool
    let content: AnyView
}

/// A disc or a pin, as an obstacle for the labels.
private struct LabelMarker {
    let coordinate: CLLocationCoordinate2D
    let size: CGFloat
    /// True for a friend's disc, which may have been moved clear of my dot.
    let clearsMe: Bool
    /// The friend, for a disc: a friend in a bubble has no disc.
    let friend: FriendID?
}

/// A friend with a position, for the discs drawn clear of my dot.
private struct NearMeFriend: Identifiable {
    let place: FriendPlace
    let coordinate: CLLocationCoordinate2D
    var id: FriendID { place.id }
}

/// Where a friend's disc is drawn: where she is, or, when that is under my dot or my "Tu", moved
/// straight away from me until it stands clear (`NearMe`).
private func clearedSpot(of coordinate: CLLocationCoordinate2D, me: CGPoint?, proxy: MapProxy, radius: CGFloat) -> (point: CGPoint, trueCenter: CGPoint, clearance: NearMe.Clearance?)? {
    guard let raw = proxy.convert(coordinate, to: .local) else { return nil }
    guard let me else { return (raw, raw, nil) }
    var clearance = NearMe.cleared(marker: raw, me: me, radius: radius)
    // Moving the disc clear of my dot is a move in screen points. Zoomed in, a few dozen points
    // are a few metres; zoomed out to a whole county they are a hundred kilometres, and the
    // friend standing next to me appeared in another town. So the move is limited to what
    // 30 m look like at this zoom: zoomed out, the disc just peeks out from behind my dot.
    if clearance.isDisplaced,
       let here = proxy.convert(me, from: .local),
       let aside = proxy.convert(CGPoint(x: me.x + 100, y: me.y), from: .local) {
        let metersPerPoint = Geo.distanceMeters(
            from: Coordinate(latitude: here.latitude, longitude: here.longitude),
            to: Coordinate(latitude: aside.latitude, longitude: aside.longitude)
        ) / 100
        if metersPerPoint > 0 {
            let limit = max(16, 30 / metersPerPoint)
            let moved = hypot(clearance.point.x - me.x, clearance.point.y - me.y)
            if moved > limit {
                clearance = NearMe.Clearance(
                    point: CGPoint(x: me.x + clearance.direction.dx * limit, y: me.y + clearance.direction.dy * limit),
                    isDisplaced: true, direction: clearance.direction
                )
            }
        }
    }
    return (clearance.point, raw, clearance.isDisplaced ? clearance : nil)
}

/// A friend's disc as a map annotation: hidden (but still there for taps and VoiceOver) while
/// `NearMeOverlay` draws it elsewhere, so she is not shown twice.
private struct MapFriendDisc: View {
    let proxy: MapProxy
    let camera: LiveCamera
    let me: CLLocationCoordinate2D?
    let coordinate: CLLocationCoordinate2D
    let place: FriendPlace
    let isSelected: Bool
    let heading: HeadingState
    let friends: [NearMeFriend]
    let selection: MapSelection?

    var body: some View {
        // Reading the camera makes this view follow every move of the map.
        _ = camera.camera
        let mePoint = me.flatMap { proxy.convert($0, to: .local) }
        let isMoved = clearedSpot(of: coordinate, me: mePoint, proxy: proxy, radius: FriendMarker.footprint / 2)?.clearance != nil
        let isGrouped = friendClusters(friends: friends, selection: selection, me: me, proxy: proxy)
            .contains { $0.members.contains(place.id) }
        return FriendMarker(place: place, isSelected: isSelected, heading: heading)
            .opacity(isMoved || isGrouped ? 0 : 1)
    }
}

/// The friends whose discs overlap on screen now, as bubbles, by where the discs are drawn (a
/// friend moved clear of my dot, `NearMe`, counts where she was moved to). The selected friend is
/// never grouped.
@MainActor private func friendClusters(friends: [NearMeFriend], selection: MapSelection?, me: CLLocationCoordinate2D?, proxy: MapProxy) -> [FriendCluster] {
    guard friends.count > 1 else { return [] }
    let mePoint = me.flatMap { proxy.convert($0, to: .local) }
    var points: [(id: FriendID, point: CGPoint)] = []
    for friend in friends {
        // Where the disc is drawn, so a friend moved clear of my dot is grouped by where she shows.
        guard let spot = clearedSpot(of: friend.coordinate, me: mePoint, proxy: proxy, radius: FriendMarker.footprint / 2) else { continue }
        points.append((friend.id, spot.point))
    }
    var selected: FriendID?
    if case let .friend(id)? = selection { selected = id }
    return FriendClusters.make(points: points, apart: selected)
}

/// The bubbles of overlapping friends.
private struct ClusterOverlay: View {
    let proxy: MapProxy
    let camera: LiveCamera
    let me: CLLocationCoordinate2D?
    let friends: [NearMeFriend]
    let selection: MapSelection?
    let onTap: ([FriendID]) -> Void

    var body: some View {
        // Reading the camera makes this view follow every move of the map.
        _ = camera.camera
        return GeometryReader { _ in
            ForEach(friendClusters(friends: friends, selection: selection, me: me, proxy: proxy)) { cluster in
                FriendClusterBubble(count: cluster.members.count)
                    .position(cluster.center)
                    .onTapGesture { onTap(cluster.members) }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Strings.friendClusterLabel(count: cluster.members.count))
                    .accessibilityHint(Strings.friendClusterHint)
                    .accessibilityAddTraits(.isButton)
            }
        }
    }
}

/// The discs of the friends that stand within my dot and my "Tu", moved clear of them with a thin
/// line to where they really are. The map's own disc of such a friend stays under my marker, so a
/// tap on the moved disc selects her the same way.
private struct NearMeOverlay: View {
    let proxy: MapProxy
    let camera: LiveCamera
    let me: CLLocationCoordinate2D?
    let friends: [NearMeFriend]
    let selection: MapSelection?
    let onSelect: (MapSelection?) -> Void
    let heading: HeadingState

    var body: some View {
        // Reading the camera makes this view follow every move of the map.
        _ = camera.camera
        return GeometryReader { _ in
            let mePoint = me.flatMap { proxy.convert($0, to: .local) }
            let grouped = Set(friendClusters(friends: friends, selection: selection, me: me, proxy: proxy).flatMap(\.members))
            ForEach(friends) { friend in
                if !grouped.contains(friend.id),
                   let spot = clearedSpot(of: friend.coordinate, me: mePoint, proxy: proxy, radius: FriendMarker.footprint / 2),
                   let clearance = spot.clearance {
                    NearMeLeader(
                        from: spot.trueCenter, clearance: clearance,
                        color: friend.place.currentColor(at: Date()), discRadius: FriendMarker.discSize / 2
                    )
                    FriendMarker(place: friend.place, isSelected: selection == .friend(friend.id), heading: heading)
                        .position(spot.point)
                        .onTapGesture { onSelect(.friend(friend.id)) }
                        .accessibilityHidden(true)
                }
            }
        }
    }
}

/// The names, over the map, each by its marker and never on my dot or "Tu".
private struct LabelOverlay: View {
    let proxy: MapProxy
    let camera: LiveCamera
    let labels: [MapLabel]
    let me: CLLocationCoordinate2D?
    let markers: [LabelMarker]
    let friends: [NearMeFriend]
    let selection: MapSelection?

    var body: some View {
        // Reading the camera makes this view follow every move of the map.
        _ = camera.camera
        // The proxy converts reliably only once the map has its geometry, so inside the reader.
        return GeometryReader { _ in
            let mePoint = me.flatMap { proxy.convert($0, to: .local) }
            // A friend in a bubble has no disc and no name; the bubble is the obstacle instead.
            let bubbles = friendClusters(friends: friends, selection: selection, me: me, proxy: proxy)
            let grouped = Set(bubbles.flatMap(\.members))
            let markerRects = markers.filter { $0.friend.map { !grouped.contains($0) } ?? true }.compactMap { marker in
                Self.point(of: marker.coordinate, clearsMe: marker.clearsMe, size: marker.size, me: mePoint, proxy: proxy).map {
                    CGRect(x: $0.x - marker.size / 2, y: $0.y - marker.size / 2, width: marker.size, height: marker.size)
                }
            } + bubbles.map {
                CGRect(
                    x: $0.center.x - FriendClusters.bubbleSize / 2, y: $0.center.y - FriendClusters.bubbleSize / 2,
                    width: FriendClusters.bubbleSize, height: FriendClusters.bubbleSize
                )
            }
            NameLabelLayout(me: mePoint, markers: markerRects) {
                ForEach(labels.filter { label in
                    if case let .friend(id) = label.id { return !grouped.contains(id) }
                    return true
                }) { label in
                    if let point = Self.point(of: label.coordinate, clearsMe: label.clearsMe, size: FriendMarker.footprint, me: mePoint, proxy: proxy) {
                        label.content
                            .labelAnchor(point, gap: label.offset, isPriority: label.isSelected)
                    }
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Where a marker's centre is drawn: its own place, or, for a friend under my dot, where
    /// `NearMeOverlay` puts her disc.
    private static func point(of coordinate: CLLocationCoordinate2D, clearsMe: Bool, size: CGFloat, me: CGPoint?, proxy: MapProxy) -> CGPoint? {
        guard clearsMe else { return proxy.convert(coordinate, to: .local) }
        return clearedSpot(of: coordinate, me: me, proxy: proxy, radius: size / 2)?.point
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
