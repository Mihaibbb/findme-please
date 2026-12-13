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
/// Layers, bottom to top: the line, friends' discs and place pins (MapKit annotations), the crowd
/// badges (drawn over the map, so they leave out any spot a disc or a pin covers), every name
/// label, then my dot and "Tu". The labels are drawn over the map, not as annotations, so no disc
/// can cover a name; they are laid out around my dot (`NameLabelLayout`), and my marker is drawn
/// last, so I can always find myself.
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
    /// The camera settled: the camera itself, the whole rectangle on screen and the uncovered
    /// part of it, for flights (`MapFlight`).
    var onCameraObserved: (MapCamera, MKMapRect, MKMapRect) -> Void = { _, _, _ in }
    /// The camera is moving (called on every frame): lets the screen tell the person's pan from its own flights.
    var onCameraMoving: (MapCamera) -> Void = { _ in }
    /// When the flight the app is making ends (a time in the past when there is none): the
    /// heading-up driver waits for it, so it never cuts a flight short.
    var flightEnd: () -> Date = { .distantPast }

    /// A position is drawn with its accuracy circle only when it is this vague, in metres.
    private static let accuracyCircleThreshold = 15.0

    /// The camera while it moves, read only by the overlays, so a pan redraws those alone.
    @State private var liveCamera = LiveCamera()
    @State private var insets = EdgeInsets()
    @State private var innerHeight: CGFloat = 0
    @Environment(\.meetingCenter) private var meeting

    var body: some View {
        MapReader { proxy in
            map(proxy: proxy)
                .meetingPointLongPress(proxy: proxy)
                .overlay {
                    // Under the names and the discs that are drawn over the map.
                    if !crowdCells.isEmpty {
                        CrowdMapOverlay(
                            proxy: proxy, camera: liveCamera, cells: crowdCells, obstacles: crowdObstacles,
                            me: me.coordinate.map(Self.location)
                        )
                    }
                }
                .overlay {
                    LabelOverlay(
                        proxy: proxy, camera: liveCamera, labels: labels,
                        me: me.coordinate.map(Self.location), friends: nearMeFriends, markers: markers
                    )
                }
                .overlay {
                    // A friend next to me is drawn here, moved clear of my dot and my "Tu"; friends
                    // too close to tell apart are one count bubble.
                    NearMeOverlay(
                        proxy: proxy, camera: liveCamera, me: me.coordinate.map(Self.location),
                        friends: nearMeFriends, selection: selection, onSelect: onSelect, heading: heading,
                        onZoomIn: zoomIn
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
                    HeadingUpDriver(heading: heading, isOn: headingUp, camera: liveCamera, flightEnd: flightEnd) { position = .camera($0) }
                }
        }
        .onGeometryChange(for: EdgeInsets.self) { $0.safeAreaInsets } action: { insets = $0 }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { innerHeight = $0 }
        #if DEBUG
        .task { await applyDemoZoom() }
        #endif
    }

    #if DEBUG
    /// DEBUG only, for screenshots: `-FFDemoData YES -FFDemoMapMeters <n>` puts the camera on me,
    /// `n` metres from the ground, a moment after launch (the framing of the screen has run by then).
    private func applyDemoZoom() async {
        let defaults = UserDefaults.standard
        guard defaults.bool(forKey: "FFDemoData"), defaults.double(forKey: "FFDemoMapMeters") > 0 else { return }
        try? await Task.sleep(for: .seconds(2))
        guard let mine = me.coordinate else { return }
        position = .camera(MapCamera(
            centerCoordinate: Self.location(mine), distance: defaults.double(forKey: "FFDemoMapMeters"), heading: 0, pitch: 0
        ))
        // The screen keeps re-fitting everyone until it hears that the person moved the map.
        onUserMovedCamera()
    }
    #endif

    private func map(proxy: MapProxy) -> some View {
        Map(position: $position, interactionModes: [.pan, .zoom], selection: Binding(get: { selection }, set: { onSelect($0) })) {
            VenueMapContent(level: VenueZoom.shared.level, avoiding: places.compactMap(\.mapCoordinate) + (me.coordinate.map { [$0] } ?? []))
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
                        // Invisible while `NearMeOverlay` draws her elsewhere.
                        MapFriendDisc(
                            proxy: proxy, camera: liveCamera, me: me.coordinate.map(Self.location),
                            friends: nearMeFriends, place: place,
                            isSelected: selection == .friend(place.id), heading: heading
                        )
                    }
                    .annotationTitles(.hidden)
                    .tag(MapSelection.friend(place.id))
                }
            }
            if let mine = me.coordinate {
                if let accuracy = me.accuracyMeters, accuracy > Self.accuracyCircleThreshold {
                    MapCircle(center: Self.location(mine), radius: accuracy)
                        .foregroundStyle(BrandTheme.active.me.opacity(0.12))
                        .stroke(BrandTheme.active.me.opacity(0.4), lineWidth: 1)
                }
            }
        }
        .mapStyle(.standard(elevation: VenueUI.shared.tiltIntent == true ? .realistic : VenueZoom.shared.elevation, emphasis: .muted, pointsOfInterest: .excludingAll))
        .mapControls { MapScaleView() }
        .onMapCameraChange(frequency: .onEnd) { context in
            VenueZoom.shared.update(context)
            meeting?.placer.cameraSettled(at: context.camera.centerCoordinate)
            let uncovered = MapFraming.uncovered(context.rect, top: insets.top, bottom: insets.bottom, innerHeight: innerHeight)
            onCameraSettled(uncovered)
            onCameraObserved(context.camera, context.rect, uncovered)
        }
        .onMapCameraChange(frequency: .continuous) { context in
            liveCamera.camera = context.camera
            onCameraMoving(context.camera)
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

    /// Every pin, which the labels keep off when they can (the discs are laid out by `DiscArrangement`).
    private var markers: [LabelMarker] {
        spots.map { LabelMarker(coordinate: Self.location($0.place.coordinate), size: PlacePin.footprint) }
    }

    /// A tap on a count bubble: the map moves to the friends in it and closes in, so they part.
    /// When it is already as close as it goes and they still do not part, the first of them is
    /// opened instead, which then leaves the bubble.
    private func zoomIn(on coordinate: CLLocationCoordinate2D, friends: [FriendID]) {
        let current = liveCamera.camera
        if let current, current.distance <= 150, let first = friends.first {
            onSelect(.friend(first))
            return
        }
        onUserMovedCamera()
        withAnimation(MapFlight.animation) {
            position = .camera(MapCamera(
                centerCoordinate: coordinate, distance: max((current?.distance ?? 600) / 3, 120),
                heading: current?.heading ?? 0, pitch: current?.pitch ?? 0
            ))
        }
    }

    /// The map annotations the crowd badges keep clear of: discs, pins and the meeting flag.
    private var crowdObstacles: [CrowdObstacle] {
        var result = places.compactMap { place in
            place.mapCoordinate.map { CrowdObstacle(coordinate: Self.location($0), size: FriendMarker.footprint) }
        }
        result += spots.map { CrowdObstacle(coordinate: Self.location($0.place.coordinate), size: PlacePin.footprint) }
        if let point = meeting?.point {
            // The flag stands on its coordinate.
            result.append(CrowdObstacle(coordinate: Self.location(point.coordinate), size: 44, centerDown: -22))
        }
        return result
    }

    private var nearMeFriends: [NearMeFriend] {
        places.compactMap { place in
            place.mapCoordinate.map { NearMeFriend(place: place, coordinate: Self.location($0)) }
        }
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
final class LiveCamera {
    var camera: MapCamera?
}

/// The latest camera, written on every frame and read on demand: unlike `LiveCamera` nothing
/// observes it, so the screen that holds it does not redraw when it changes.
final class LatestCamera {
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
    /// When the app's own flight ends: no turn is made before it, since a turn is built from the
    /// camera as it is mid-flight and would take the flight's place.
    let flightEnd: () -> Date
    let apply: (MapCamera) -> Void

    /// Smaller turns than this are not worth a camera update.
    private static let tolerance = 2.0
    /// The shortest time between two camera updates: the length of one turn's animation.
    private static let interval: TimeInterval = 0.25
    /// The fastest the map turns after the phone: a calm 100 degrees a second, so a swung phone
    /// never whips the map (the heading is already filtered, `HeadingFilter`).
    private static let maxTurnPerSecond = 100.0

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
        // Following the phone, a turn is at most one interval's share of the calm rate; the next
        // one (the camera's heading changes) carries on.
        let reach = Self.maxTurnPerSecond * Self.interval
        if isOn { difference = max(-reach, min(reach, difference)) }
        // A flight in progress (the camera lane) is never interrupted: wait for its end.
        let flying = flightEnd().timeIntervalSinceNow
        let wait = max(Self.interval - Date().timeIntervalSince(lastTurn), flying > 0 ? flying + 0.05 : 0)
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
            let heading = isOn ? HeadingFilter.wrap(current.heading + difference) : target
            apply(MapCamera(centerCoordinate: current.centerCoordinate, distance: current.distance, heading: heading, pitch: current.pitch))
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
    /// The selected friend's or place's name: placed first and drawn last.
    let isSelected: Bool
    let content: AnyView
}

/// A disc or a pin, as an obstacle for the labels.
private struct LabelMarker {
    let coordinate: CLLocationCoordinate2D
    let size: CGFloat
}

/// A friend with a position, for the discs drawn clear of my dot.
private struct NearMeFriend: Identifiable {
    let place: FriendPlace
    let coordinate: CLLocationCoordinate2D
    var id: FriendID { place.id }
}

/// Where each friend is drawn, from where each really is on the screen now (`DiscArrangement`).
private struct FriendArrangement {
    let friends: [NearMeFriend]
    let placed: [DiscArrangement.Placed]

    @MainActor
    init(_ all: [NearMeFriend], me: CGPoint?, proxy: MapProxy) {
        var kept: [NearMeFriend] = []
        var points: [CGPoint] = []
        for friend in all {
            if let point = proxy.convert(friend.coordinate, to: .local) {
                kept.append(friend)
                points.append(point)
            }
        }
        friends = kept
        placed = DiscArrangement.arrange(points: points, me: me, discRadius: FriendMarker.discSize / 2)
    }

    func placement(of id: FriendID) -> DiscArrangement.Placed? {
        guard let index = friends.firstIndex(where: { $0.id == id }) else { return nil }
        return placed.first { $0.members.contains(index) }
    }

    /// True when the map's own disc of this friend is not where she is drawn.
    func isElsewhere(_ id: FriendID) -> Bool {
        guard let placement = placement(of: id) else { return false }
        return placement.isBubble || placement.isDisplaced
    }

    func friendIDs(in placement: DiscArrangement.Placed) -> [FriendID] {
        placement.members.map { friends[$0].id }
    }

    /// The average of the members' coordinates, for the camera to close in on.
    func coordinate(of placement: DiscArrangement.Placed) -> CLLocationCoordinate2D {
        let members = placement.members.map { friends[$0].coordinate }
        let count = Double(members.count)
        return CLLocationCoordinate2D(
            latitude: members.reduce(0) { $0 + $1.latitude } / count,
            longitude: members.reduce(0) { $0 + $1.longitude } / count
        )
    }
}

/// A friend's disc as a map annotation: hidden (but still there for taps and VoiceOver) while
/// `NearMeOverlay` draws her elsewhere, so she is not shown twice.
private struct MapFriendDisc: View {
    let proxy: MapProxy
    let camera: LiveCamera
    let me: CLLocationCoordinate2D?
    let friends: [NearMeFriend]
    let place: FriendPlace
    let isSelected: Bool
    let heading: HeadingState

    var body: some View {
        // Reading the camera makes this view follow every move of the map.
        _ = camera.camera
        let mePoint = me.flatMap { proxy.convert($0, to: .local) }
        let isMoved = FriendArrangement(friends, me: mePoint, proxy: proxy).isElsewhere(place.id)
        return FriendMarker(place: place, isSelected: isSelected, heading: heading)
            .opacity(isMoved ? 0 : 1)
    }
}

/// The friends that are not drawn at their own place by the map: a disc moved clear of my dot and
/// my "Tu" with a thin line to where she really is, or one count bubble for friends too close to
/// tell apart (`DiscArrangement`). The map's own disc of such a friend stays where she is, so a tap
/// on a moved disc selects her the same way; a tap on a bubble closes the map in on them.
private struct NearMeOverlay: View {
    let proxy: MapProxy
    let camera: LiveCamera
    let me: CLLocationCoordinate2D?
    let friends: [NearMeFriend]
    let selection: MapSelection?
    let onSelect: (MapSelection?) -> Void
    let heading: HeadingState
    let onZoomIn: (CLLocationCoordinate2D, [FriendID]) -> Void

    var body: some View {
        // Reading the camera makes this view follow every move of the map.
        _ = camera.camera
        return GeometryReader { _ in
            let mePoint = me.flatMap { proxy.convert($0, to: .local) }
            let arrangement = FriendArrangement(friends, me: mePoint, proxy: proxy)
            ForEach(arrangement.placed.filter { $0.isBubble || $0.isDisplaced }, id: \.members) { placement in
                let clearance = NearMe.Clearance(point: placement.center, isDisplaced: true, direction: placement.direction)
                if placement.isBubble {
                    let ids = arrangement.friendIDs(in: placement)
                    let lone = ids.count == 1 ? arrangement.friends[placement.members[0]].place : nil
                    NearMeLeader(
                        from: placement.trueCenter, clearance: clearance, color: lone?.currentColor(at: Date()) ?? .secondary,
                        discRadius: DiscArrangement.bubbleSize / 2
                    )
                    FriendCountBubble(
                        text: lone?.initials ?? "\(ids.count)", tint: lone?.color,
                        isSelected: selection.map { selected in ids.contains { .friend($0) == selected } } ?? false
                    )
                        .position(placement.center)
                        .onTapGesture {
                            if ids.count == 1 { onSelect(.friend(ids[0])) } else { onZoomIn(arrangement.coordinate(of: placement), ids) }
                        }
                } else {
                    let friend = arrangement.friends[placement.members[0]]
                    NearMeLeader(
                        from: placement.trueCenter, clearance: clearance,
                        color: friend.place.currentColor(at: Date()), discRadius: FriendMarker.discSize / 2
                    )
                    FriendMarker(place: friend.place, isSelected: selection == .friend(friend.id), heading: heading)
                        .position(placement.center)
                        .onTapGesture { onSelect(.friend(friend.id)) }
                        .accessibilityHidden(true)
                }
            }
        }
    }
}

/// The names, over the map, each by its marker and never on my dot or "Tu". A friend inside a
/// count bubble has no name here: the bubble stands for them.
private struct LabelOverlay: View {
    let proxy: MapProxy
    let camera: LiveCamera
    let labels: [MapLabel]
    let me: CLLocationCoordinate2D?
    let friends: [NearMeFriend]
    let markers: [LabelMarker]

    var body: some View {
        // Reading the camera makes this view follow every move of the map.
        _ = camera.camera
        // The proxy converts reliably only once the map has its geometry, so inside the reader.
        return GeometryReader { _ in
            let mePoint = me.flatMap { proxy.convert($0, to: .local) }
            let arrangement = FriendArrangement(friends, me: mePoint, proxy: proxy)
            let markerRects = markers.compactMap { marker in
                proxy.convert(marker.coordinate, to: .local).map {
                    CGRect(x: $0.x - marker.size / 2, y: $0.y - marker.size / 2, width: marker.size, height: marker.size)
                }
            } + arrangement.placed.map { placement in
                let size = placement.isBubble ? FriendCountBubble.footprint : FriendMarker.footprint
                return CGRect(x: placement.center.x - size / 2, y: placement.center.y - size / 2, width: size, height: size)
            }
            NameLabelLayout(me: mePoint, markers: markerRects) {
                ForEach(labels) { label in
                    if let point = point(of: label, arrangement: arrangement) {
                        label.content
                            .labelAnchor(point, gap: label.offset, isPriority: label.isSelected)
                    }
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Where a label's marker is drawn: a friend's disc where `DiscArrangement` puts it (no label
    /// at all for a friend inside a bubble), a pin where it is.
    private func point(of label: MapLabel, arrangement: FriendArrangement) -> CGPoint? {
        guard case let .friend(id) = label.id else { return proxy.convert(label.coordinate, to: .local) }
        guard let placement = arrangement.placement(of: id), !placement.isBubble else { return nil }
        return placement.center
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
