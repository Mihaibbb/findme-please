import FriendFinderKit
import MapKit
import SwiftUI

/// The main screen for a person in a group: the map (or the radar when there is no internet),
/// the friends panel at the bottom, and the selected friend's card above it.
struct MapScreen: View {
    @Bindable var model: AppModel
    @State private var confirmLeave = false
    @State private var position: MapCameraPosition = .automatic
    /// What the camera keeps in view. `nil` once the person moved the map, until they press
    /// "Toți" or "Eu" or select a friend: the app never fights their hand.
    @State private var cameraTarget: CameraTarget? = .all
    /// The first fit happened; until then the map waits for positions.
    @State private var hasFramed = false
    /// The map rectangle on screen when the camera last settled.
    @State private var visibleRect: MKMapRect?
    /// The radar distance the person pinched to; `nil` follows the friends.
    @State private var radarScaleIndex: Int?
    @State private var showsOfflineNote = false
    @State private var screenHeight: CGFloat = 800
    @Environment(\.dynamicTypeSize) private var typeSize

    private var places: [FriendPlace] { FriendPlaces.make(friends: model.friends, me: model.me) }

    private var showsLocationHint: Bool {
        model.status.location == .whenInUse && !model.locationHintDismissed
    }

    /// The app, not the person, put the radar up because the internet is missing.
    private var isOfflineRadar: Bool { model.chosenView == nil && model.mapView == .radar }

    var body: some View {
        NavigationStack(path: $model.path) {
            content(places: places)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { screenHeight = $0 }
                .navigationDestination(for: FriendID.self) { id in
                    CompassScreen(model: model, friendID: id)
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
                .task { await model.requestNotificationsIfNeeded() }
        }
    }

    // MARK: Layout

    private func content(places: [FriendPlace]) -> some View {
        Group {
            switch model.mapView {
            case .map:
                FriendMapView(
                    me: model.me,
                    places: places,
                    selection: $model.selectedFriend,
                    position: $position,
                    onUserMovedCamera: { cameraTarget = nil },
                    onCameraSettled: { visibleRect = $0 }
                )
            case .radar:
                RadarView(
                    me: model.me,
                    places: places,
                    selection: $model.selectedFriend,
                    pinnedScaleIndex: $radarScaleIndex
                )
            }
        }
        // The insets go on the map itself, so MapKit keeps its legal notice, scale and framing
        // in the part of the map that is not covered.
        .safeAreaInset(edge: .top, spacing: 0) { topBanners }
        .safeAreaInset(edge: .bottom, spacing: 0) { bottom(places: places) }
        .onAppear {
            if let id = model.selectedFriend { cameraTarget = .friend(id) }
            followTarget()
        }
        .onChange(of: model.me) { followTarget() }
        .onChange(of: model.friends) { followTarget() }
        .onChange(of: model.mapView) { followTarget() }
        .onChange(of: model.selectedFriend) { _, id in
            if let id {
                frame(.friend(id))
            } else {
                // Clearing the selection is not a request to move the map.
                cameraTarget = nil
            }
        }
        .onChange(of: model.chosenView) { showsOfflineNote = false }
        .task(id: isOfflineRadar) {
            // Shown once per launch, and only when the internet stays away for a few seconds:
            // right after launch it is often just not confirmed yet.
            guard isOfflineRadar, !model.offlineRadarNoteSeen else { return }
            try? await Task.sleep(for: .seconds(6))
            guard !Task.isCancelled, isOfflineRadar else { return }
            model.offlineRadarNoteSeen = true
            withAnimation { showsOfflineNote = true }
            try? await Task.sleep(for: .seconds(12))
            withAnimation { showsOfflineNote = false }
        }
        .animation(.snappy(duration: 0.3), value: model.selectedFriend)
    }

    /// Connection problem, pause, location advice, and the radar's one-time explanation, each on
    /// a material background so it reads over map imagery.
    private var topBanners: some View {
        VStack(spacing: 0) {
            ConnectionBanner(model: model)
            PausedBanner(model: model)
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

    private func bottom(places: [FriendPlace]) -> some View {
        VStack(spacing: 10) {
            cameraButtons
            if let place = places.first(where: { $0.id == model.selectedFriend }) {
                SelectedFriendCard(
                    model: model,
                    place: place,
                    onOpenCompass: { model.openCompass(place.id) },
                    onClose: { model.selectedFriend = nil }
                )
                .id(place.id)
                // Larger text would leave no map above the card; the panel's list has it all.
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                .padding(.horizontal, 12)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            FriendsPanel(model: model, places: places, expandedHeight: max(220, screenHeight * 0.4))
        }
    }

    private var cameraButtons: some View {
        HStack(spacing: 8) {
            Spacer()
            if model.mapView == .map {
                floatingButton(Strings.centerMe, systemImage: "location.fill", label: Strings.centerMeLabel) {
                    frame(.me)
                }
            }
            floatingButton(Strings.fitAll, systemImage: "person.3.fill", label: Strings.fitAllLabel) {
                frame(.all)
            }
        }
        .padding(.horizontal, 12)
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
            .fixedSize()
            .accessibilityLabel(Strings.viewSwitchLabel)
        }
        ToolbarItem(placement: .topBarTrailing) {
            Button {
                model.showGroupCode()
            } label: {
                Image(systemName: "qrcode")
            }
            .buttonStyle(.borderedProminent)
            .accessibilityLabel(Strings.showGroupCode)
        }
    }

    private var moreMenu: some View {
        Menu {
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
            Section {
                Button { model.showsPermissions = true } label: {
                    Label(Strings.permissionsOpen, systemImage: "checkmark.shield")
                }
                Button { model.showsDiagnostics = true } label: {
                    Label(Strings.diagnosticsOpen, systemImage: "stethoscope")
                }
            }
            Section {
                Button(role: .destructive) { confirmLeave = true } label: {
                    Label(Strings.leaveGroup, systemImage: "rectangle.portrait.and.arrow.right")
                }
            }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .accessibilityLabel(Strings.moreMenu)
    }

    // MARK: Camera

    /// Points the map at `target` (or resets the radar for "Toți"), and keeps following it.
    private func frame(_ target: CameraTarget) {
        cameraTarget = target
        if model.mapView == .radar {
            if target == .all { radarScaleIndex = nil }
            return
        }
        guard let rect = MapFraming.rect(for: target, me: model.me, places: places, current: visibleRect) else { return }
        let animate = hasFramed
        hasFramed = true
        if animate {
            withAnimation(.easeInOut(duration: 0.6)) { position = .rect(rect) }
        } else {
            position = .rect(rect)
        }
    }

    /// Fits the target the first time there is something to show, then moves only when part of it
    /// leaves the screen. Does nothing after the person moved the map.
    private func followTarget() {
        guard model.mapView == .map, let target = cameraTarget else { return }
        guard hasFramed, let visibleRect else {
            frame(target)
            return
        }
        if !MapFraming.isShowing(target, me: model.me, places: places, in: visibleRect) {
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
    }))
}

#Preview("Radar, fără internet") {
    MapScreen(model: AppModel(finder: DemoFriendFinder(name: "Mihai", inGroup: true, scene: .downtown)))
}

#Preview("Prieten selectat") {
    let model = AppModel(finder: DemoFriendFinder(name: "Mihai", inGroup: true, scene: .downtown) {
        $0.internetReachable = true
    })
    model.selectedFriend = FriendID(rawValue: 0xF6)
    return MapScreen(model: model)
}

#Preview("Nimeni încă") {
    MapScreen(model: AppModel(finder: DemoFriendFinder(name: "Mihai", inGroup: true, hasFriends: false) {
        $0.internetReachable = true
    }))
}
