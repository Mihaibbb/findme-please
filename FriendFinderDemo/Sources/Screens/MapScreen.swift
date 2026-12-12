import FriendFinderKit
import MapKit
import SwiftUI

/// The main screen for a person in a group, in the style of Find My: the map (or the radar once
/// the internet is lost) with the crowd layer, the places and the friends; the "Persoane |
/// Locuri" panel at the bottom; and, when something is selected, its card in place of the panel.
struct MapScreen: View {
    @Bindable var model: AppModel
    @State private var confirmLeave = false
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
    @State private var screenHeight: CGFloat = 800
    @Environment(\.dynamicTypeSize) private var typeSize

    private var places: [FriendPlace] { FriendPlaces.make(friends: model.friends, me: model.me) }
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
                .confirmationDialog(Strings.leaveGroupConfirmTitle, isPresented: $confirmLeave, titleVisibility: .visible) {
                    Button(Strings.leaveGroup, role: .destructive) { model.leaveGroup() }
                    Button(Strings.cancel, role: .cancel) {}
                } message: {
                    Text(Strings.leaveGroupConfirmMessage)
                }
                .sheet(isPresented: $model.showsPermissions) {
                    PermissionsScreen(model: model, finishTitle: Strings.done) { model.showsPermissions = false }
                }
                .diagnosticsSheet(model)
                .sheet(isPresented: $model.showsAnnouncements) {
                    AnnouncementsScreen(center: model.announcements) { model.showsAnnouncements = false }
                }
                .sheet(isPresented: $model.showsOrganizer) {
                    OrganizerEntryView(finder: model.finder)
                }
                .crowdConsentSheet(model)
                .featureHooks(model)
                .task { await model.requestNotificationsIfNeeded() }
                .onChange(of: model.isAnnouncementBannerInFront, initial: true) { _, inFront in
                    model.pings.setAnnouncementBannerInFront(inFront)
                }
                .onDisappear { model.pings.setAnnouncementBannerInFront(false) }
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
            VenueCameraButton(model: model, position: $position, onFly: { cameraTarget = nil }).padding(12)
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
                    onOpen: { model.showsAnnouncements = true },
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
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
                    .shadow(color: .black.opacity(0.12), radius: 4, y: 1)
                    .padding(.horizontal)
                    .padding(.top, 8)
                    .onTapGesture { withAnimation { showsOfflineNote = false } }
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
    }

    private func bottom(places: [FriendPlace], spots: [PlaceSpot]) -> some View {
        VStack(spacing: 10) {
            HStack(alignment: .bottom, spacing: 8) {
                if !crowdCells.isEmpty { CrowdLegend() }
                Spacer(minLength: 0)
                cameraButtons
            }
            .padding(.horizontal, 12)
            // The selected friend or place replaces the panel, as in Find My; closing the card
            // brings the panel back.
            if model.meeting.showsCard {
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
        HStack(spacing: 8) {
            if model.mapView == .map {
                floatingButton(Strings.centerMe, systemImage: "location.fill", label: Strings.centerMeLabel) {
                    frame(.me)
                }
            }
            floatingButton(Strings.fitAll, systemImage: "person.3.fill", label: Strings.fitAllLabel) {
                frame(.all)
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    private func floatingButton(_ title: String, systemImage: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            // With large text the words would cover the map; the icon stays, and VoiceOver
            // still reads the label.
            Label(title, systemImage: systemImage)
                .labelStyle(AdaptiveLabelStyle(iconOnly: typeSize.isAccessibilitySize))
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, typeSize.isAccessibilitySize ? 10 : 14)
                .padding(.vertical, 10)
                .background(.regularMaterial, in: Capsule())
                .shadow(color: .black.opacity(0.18), radius: 4, y: 1)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    // MARK: Toolbar

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            moreMenu
        }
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
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.circle)
            .accessibilityLabel(Strings.showGroupCode)
        }
    }

    private var unreadAnnouncements: Int {
        model.status.announcementsAvailable ? model.announcements.unreadCount : 0
    }

    private var moreMenu: some View {
        Menu {
            if model.status.announcementsAvailable {
                Section {
                    Button { model.showsAnnouncements = true } label: {
                        Label(
                            unreadAnnouncements > 0 ? Strings.announcementsMenuUnread(unreadAnnouncements) : Strings.announcementsMenu,
                            systemImage: unreadAnnouncements > 0 ? "megaphone.fill" : "megaphone"
                        )
                    }
                }
            }
            if model.status.isSharing {
                Section(Strings.sharingOn) {
                    Button(Strings.pause15) { model.pauseSharing(.quarterHour) }
                    Button(Strings.pause60) { model.pauseSharing(.hour) }
                    Button(Strings.pauseUntilResumed) { model.pauseSharing(.untilResumed) }
                }
            } else {
                Section(Strings.pausedBannerTitle) {
                    Button { model.resumeSharing() } label: { Label(Strings.resume, systemImage: "play.fill") }
                }
            }
            if model.status.crowdAvailable {
                Section {
                    Toggle(isOn: $model.showsCrowdLayer) {
                        Label(Strings.crowdLayerToggle, systemImage: "square.grid.3x3.fill")
                    }
                    Button { model.openCrowdConsent() } label: {
                        Label(
                            model.status.isCrowdSharing ? Strings.crowdSharingMenuOn : Strings.crowdSharingMenuOff,
                            systemImage: "person.3.sequence"
                        )
                    }
                }
            }
            FeatureMenuRows(model: model)
            Section {
                Button { model.showsPermissions = true } label: {
                    Label(Strings.permissionsOpen, systemImage: "checkmark.shield")
                }
                Button { model.showsDiagnostics = true } label: {
                    Label(Strings.diagnosticsOpen, systemImage: "stethoscope")
                }
                VenueMenuRow()
                Button { model.showsOrganizer = true } label: {
                    Label(Strings.organizerMenu, systemImage: "person.badge.key")
                }
            }
            Section {
                Button(role: .destructive) { confirmLeave = true } label: {
                    Label(Strings.leaveGroup, systemImage: "rectangle.portrait.and.arrow.right")
                }
            }
        } label: {
            Image(systemName: "ellipsis")
                .overlay(alignment: .topTrailing) {
                    if unreadAnnouncements > 0 {
                        Circle()
                            .fill(.red)
                            .frame(width: 9, height: 9)
                            .offset(x: 6, y: -5)
                    }
                }
        }
        .accessibilityLabel(unreadAnnouncements > 0 ? Strings.moreMenuUnread : Strings.moreMenu)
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

/// The title and icon, or the icon alone.
private struct AdaptiveLabelStyle: LabelStyle {
    let iconOnly: Bool

    func makeBody(configuration: Configuration) -> some View {
        if iconOnly {
            configuration.icon
        } else {
            HStack(spacing: 6) {
                configuration.icon
                configuration.title
            }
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
