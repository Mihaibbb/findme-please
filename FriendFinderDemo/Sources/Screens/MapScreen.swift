import FriendFinderKit
import MapKit
import SwiftUI

/// The "Hartă" tab, in the style of Find My: the map (or the radar once the internet is lost) with
/// the crowd layer, the places and the friends; the "Persoane | Locuri" panel at the bottom; and,
/// when something is selected, its card in place of the panel. The menu that used to sit in the
/// top left is gone: its rows live in the other tabs (see `MainTabs`).
struct MapScreen: View {
    @Bindable var model: AppModel
    @State private var position: MapCameraPosition = VenueCatalog.initialPosition
    /// What the camera keeps in view. `nil` once the person moved the map, until they press
    /// "Toți" or "Eu" or select something: the app never fights their hand.
    @State private var cameraTarget: CameraTarget? = .all
    /// The first fit happened; until then the map waits for positions.
    @State private var hasFramed = false
    /// The uncovered map rectangle on screen when the camera last settled.
    @State private var visibleRect: MKMapRect?
    /// The radar distance the person pinched to; `nil` follows the friends.
    @State private var radarScaleIndex: Int?
    @State private var showsOfflineNote = false
    /// The map turns with the phone's heading. Off by default.
    @State private var headingUp = CameraButtons.initialHeadingUp
    @State private var screenHeight: CGFloat = 800

    private var placer: MeetingPlacer { model.meeting.placer }

    private var places: [FriendPlace] { FriendPlaces.make(friends: model.friends, me: model.me, precise: model.mapPrecise) }
    private var spots: [PlaceSpot] { model.placesAvailable ? PlaceSpot.make(model.venue, me: model.me) : [] }
    private var crowdCells: [CrowdCellState] { model.drawsCrowdLayer ? CrowdStyle.drawnCells(model.crowd) : [] }

    private var showsLocationHint: Bool {
        model.status.location == .whenInUse && !model.locationHintDismissed
    }

    /// The app, not the person, put the radar up because the internet was lost.
    private var isOfflineRadar: Bool { model.chosenView == nil && model.mapView == .radar }

    var body: some View {
        let places = places
        let spots = spots
        NavigationStack(path: $model.path) {
            content(places: places, spots: spots)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { screenHeight = $0 }
                .navigationDestination(for: CompassTarget.self) { target in
                    switch target {
                    case let .friend(id): CompassScreen(model: model, friendID: id)
                    case let .place(id): PlaceCompassScreen(model: model, placeID: id)
                    case .meetingPoint: MeetingPointCompassScreen(model: model)
                    }
                }
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { toolbar }
                .readableToolbarOverMap()
                .featureHooks(model)
        }
    }

    // MARK: Layout

    private func content(places: [FriendPlace], spots: [PlaceSpot]) -> some View {
        Group {
            switch model.mapView {
            case .map:
                FriendMapView(
                    me: model.me,
                    heading: model.heading,
                    places: places,
                    spots: spots,
                    crowdCells: crowdCells,
                    selection: model.selection,
                    headingUp: headingUp && !placer.isPlacing,
                    onSelect: { model.select($0) },
                    position: $position,
                    onUserMovedCamera: { cameraTarget = nil },
                    onCameraSettled: { visibleRect = $0 }
                )
            case .radar:
                RadarView(
                    me: model.me,
                    heading: model.heading,
                    places: places,
                    spots: spots,
                    crowdCells: crowdCells,
                    selection: model.selection,
                    onSelect: { model.select($0) },
                    pinnedScaleIndex: $radarScaleIndex
                )
            }
        }
        .overlay(alignment: .topTrailing) {
            if !placer.isPlacing {
                VenueCameraButton(model: model, position: $position, onFly: { cameraTarget = nil }).padding(12)
            }
        }
        // The insets go on the map itself, so MapKit keeps its legal notice, scale and framing
        // in the part of the map that is not covered.
        .safeAreaInset(edge: .top, spacing: 0) { topBanners }
        .safeAreaInset(edge: .bottom, spacing: 0) { bottom(places: places, spots: spots) }
        .onAppear {
            if let target = target(for: model.selection) { cameraTarget = target }
            followTarget()
        }
        .onChange(of: model.me) { followTarget() }
        .onChange(of: model.friends) { followTarget() }
        .onChange(of: model.mapView) { followTarget() }
        .onChange(of: model.selectionRequest) {
            if let target = target(for: model.selection) { frame(target) }
        }
        .onChange(of: model.meeting.selectionRequest) {
            // The meeting point is not a camera target: frame it with me, and stop following.
            guard let rect = MeetingFraming.rect(me: model.me.coordinate, point: model.meeting.point?.coordinate) else { return }
            cameraTarget = nil
            if model.mapView == .map { withAnimation(.easeInOut(duration: 0.6)) { position = .rect(rect) } }
        }
        .onChange(of: placer.recenter) { _, request in
            // Placing mode asks for the map's centre to be at a place: stop following anything.
            guard let request, model.mapView == .map else { return }
            cameraTarget = nil
            withAnimation(.easeInOut(duration: 0.5)) {
                position = .rect(MeetingPlacer.rect(centeredOn: request.coordinate, current: visibleRect))
            }
        }
        // Leaving the group, the radar taking the map's place, a compass opening or another tab
        // all end placing mode: its pin has no map under it any more.
        .onChange(of: model.status.group != nil) { _, inGroup in if !inGroup { placer.cancel() } }
        .onChange(of: model.mapView) { placer.cancel() }
        .onChange(of: model.path.isEmpty) { _, empty in if !empty { placer.cancel() } }
        .onChange(of: model.selectedTab) { _, tab in if tab != .map { placer.cancel() } }
        .onDisappear { placer.cancel() }
        .onChange(of: model.selection) { _, new in
            // Clearing the selection is not a request to move the map.
            if new == nil { cameraTarget = nil }
        }
        .onChange(of: model.chosenView) { showsOfflineNote = false }
        .task(id: isOfflineRadar) {
            // Shown once per launch, and only when the internet stays away for a few seconds.
            guard isOfflineRadar, !model.offlineRadarNoteSeen else { return }
            try? await Task.sleep(for: .seconds(6))
            guard !Task.isCancelled, isOfflineRadar else { return }
            model.offlineRadarNoteSeen = true
            withAnimation { showsOfflineNote = true }
            try? await Task.sleep(for: .seconds(12))
            withAnimation { showsOfflineNote = false }
        }
        .animation(.snappy(duration: 0.3), value: model.selection)
        .animation(.snappy(duration: 0.3), value: placer.isPlacing)
        .animation(.snappy(duration: 0.3), value: model.announcements.banner?.id)
    }

    /// Connection problem, pause, an announcement, location advice, and the radar's one-time
    /// explanation, each on a material background so it reads over map imagery.
    private var topBanners: some View {
        VStack(spacing: 0) {
            ConnectionBanner(model: model)
            PausedBanner(model: model)
            if model.status.announcementsAvailable, let announcement = model.announcements.banner {
                AnnouncementBanner(
                    announcement: announcement,
                    onOpen: {
                        // A programme change opens the programme page, the rest the list.
                        model.openAnnouncements(page: AnnouncementText.isProgrammeChange(announcement) ? .programme : .list)
                    },
                    onDismiss: { model.announcements.dismissBanner() }
                )
                .padding(.horizontal)
                .padding(.top, 8)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
            if showsLocationHint {
                LocationUpgradeHint(
                    onOpenSettings: { SystemSettings.open() },
                    onDismiss: { model.locationHintDismissed = true }
                )
                .padding(.horizontal)
                .padding(.vertical, 10)
                .background(.regularMaterial)
            }
            if showsOfflineNote {
                Text(Strings.radarOfflineNote)
                    .font(.subheadline)
                    // Larger text would fill the screen and squeeze the radar.
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .multilineTextAlignment(.center)
                    // Always the whole sentence: wrap, never truncate.
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
                    .shadow(color: .black.opacity(0.12), radius: 4, y: 1)
                    .padding(.horizontal)
                    .padding(.top, 8)
                    .onTapGesture { withAnimation { showsOfflineNote = false } }
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
            // Floats over the map and the radar alike: a pill that took its own line pushed the
            // radar down while it showed and let it jump back when it hid.
            Color.clear.frame(height: 0).overlay(alignment: .top) { StatusPill(model: model) }
        }
    }

    private func bottom(places: [FriendPlace], spots: [PlaceSpot]) -> some View {
        VStack(spacing: 10) {
            HStack(alignment: .bottom, spacing: 8) {
                if !crowdCells.isEmpty, !placer.isPlacing { CrowdLegend() }
                Spacer(minLength: 0)
                cameraButtons
            }
            .padding(.horizontal, 12)
            // The selected friend or place replaces the panel, as in Find My; closing the card
            // brings the panel back.
            if placer.isPlacing {
                MeetingPlacingBar(model: model)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            } else if model.meeting.showsCard {
                MeetingPointCardSlot(model: model)
            } else if let place = places.first(where: { $0.id == model.selectedFriend }) {
                SelectedFriendCard(
                    model: model,
                    place: place,
                    onOpenCompass: { model.openCompass(place.id) },
                    onClose: { model.select(nil) }
                )
                .id(place.id)
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                .padding(.horizontal, 12)
                .padding(.bottom, 8)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            } else if let spot = spots.first(where: { $0.id == model.selectedPlaceID }) {
                SelectedPlaceCard(
                    spot: spot,
                    total: model.venue.total,
                    heading: model.heading,
                    myAccuracy: model.me.accuracyMeters,
                    onOpenCompass: { model.openPlaceCompass(spot.id) },
                    onClose: { model.select(nil) }
                )
                .id(spot.id)
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                .padding(.horizontal, 12)
                .padding(.bottom, 8)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            } else {
                BottomPanel(model: model, places: places, spots: spots, expandedHeight: max(220, screenHeight * 0.45))
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
    }

    private var cameraButtons: some View {
        CameraButtons(
            model: model, headingUp: $headingUp, placing: placer.isPlacing,
            compact: !crowdCells.isEmpty && !placer.isPlacing,
            onMe: { frame(.me) }, onAll: { frame(.all) }, onPlace: startPlacing
        )
    }

    /// "+": the map starts at my position, or where it is now when I panned away; the radar
    /// has no map to move, the point goes where I am.
    private func startPlacing() {
        let panned = model.mapView == .map && cameraTarget == nil
        model.startPlacing(at: panned || model.mapView == .radar ? nil : model.me.coordinate)
    }

    // MARK: Toolbar

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            Picker(Strings.viewSwitchLabel, selection: Binding(
                get: { model.mapView },
                set: { model.chosenView = $0 }
            )) {
                Text(Strings.viewMap).tag(MapViewKind.map)
                Text(Strings.viewRadar).tag(MapViewKind.radar)
            }
            .pickerStyle(.segmented)
            .controlSize(.small)
            .fixedSize()
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            .accessibilityLabel(Strings.viewSwitchLabel)
        }
        ToolbarItem(placement: .topBarTrailing) {
            Button {
                model.showGroupCode()
            } label: {
                Image(systemName: "qrcode")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(BrandTheme.active.onPrimary)
                    .frame(width: 36, height: 36)
                    .background(BrandTheme.active.primary, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Strings.qrButtonLabel)
        }
    }

    // MARK: Camera

    private func target(for selection: MapSelection?) -> CameraTarget? {
        switch selection {
        case let .friend(id): .friend(id)
        case let .place(id): .place(id)
        case nil: nil
        }
    }

    /// Points the map at `target` (or resets the radar for "Toți"), and keeps following it. A
    /// friend with no position to show leaves the camera where it is.
    private func frame(_ target: CameraTarget) {
        guard MapFraming.canFrame(target, places: places, spots: spots) else {
            cameraTarget = nil
            return
        }
        cameraTarget = target
        if model.mapView == .radar {
            if target == .all { radarScaleIndex = nil }
            return
        }
        guard let rect = MapFraming.rect(for: target, me: model.me, places: places, spots: spots, current: visibleRect) else { return }
        let animate = hasFramed
        hasFramed = true
        if animate {
            withAnimation(.easeInOut(duration: 0.6)) { position = .rect(rect) }
        } else {
            position = .rect(rect)
        }
    }

    /// Fits the target the first time there is something to show, then moves only when part of it
    /// leaves the uncovered part of the screen. Does nothing after the person moved the map.
    private func followTarget() {
        guard model.mapView == .map, let target = cameraTarget else { return }
        guard hasFramed, let visibleRect else {
            frame(target)
            return
        }
        if !MapFraming.isShowing(target, me: model.me, places: places, spots: spots, in: visibleRect) {
            frame(target)
        }
    }
}

private extension View {
    /// Before iOS 26 the bar is see-through over the map; give it a background there. From iOS 26
    /// its buttons have their own glass.
    @ViewBuilder
    func readableToolbarOverMap() -> some View {
        if #available(iOS 26.0, *) {
            self
        } else {
            toolbarBackground(.visible, for: .navigationBar)
        }
    }
}

#Preview("Hartă") {
    MapScreen(model: AppModel(finder: DemoFriendFinder(name: "Mihai", inGroup: true, scene: .downtown) {
        $0.internetReachable = true
        $0.nearbyPhoneCount = 14
    }))
}

#Preview("Prieten selectat") {
    let model = AppModel(finder: DemoFriendFinder(name: "Mihai", inGroup: true, scene: .downtown) {
        $0.internetReachable = true
    })
    model.select(.friend(FriendID(rawValue: 0xF6)))
    return MapScreen(model: model)
}

#Preview("Loc selectat") {
    let model = AppModel(finder: DemoFriendFinder(name: "Mihai", inGroup: true, scene: .downtown) {
        $0.internetReachable = true
    })
    model.select(.place("a000000000000001"))
    return MapScreen(model: model)
}

#Preview("Radar") {
    let model = AppModel(finder: DemoFriendFinder(name: "Mihai", inGroup: true, scene: .downtown))
    model.chosenView = .radar
    return MapScreen(model: model)
}

#Preview("Fără backend") {
    MapScreen(model: AppModel(finder: DemoFriendFinder(name: "Mihai", inGroup: true, scene: .downtown) {
        $0.internetReachable = true
        $0.crowdAvailable = false
        $0.venueAvailable = false
        $0.announcementsAvailable = false
    }))
}

#Preview("Nimeni încă") {
    MapScreen(model: AppModel(finder: DemoFriendFinder(name: "Mihai", inGroup: true, hasFriends: false) {
        $0.internetReachable = true
    }))
}
