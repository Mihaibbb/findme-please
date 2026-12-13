import FriendFinderKit
import MapKit
import SwiftUI

/// Whether the 3D venue screen is up. Shared so the map's button and the Profil row open the same one.
@MainActor @Observable
final class VenueUI {
    static let shared = VenueUI()
    var shows3D = false
    /// What the 3D button asked for (`true` tilted, `false` flat) until the camera has settled
    /// there: the button shows it and the map draws the buildings in relief from the first frame
    /// of the lift, since the map reports its pitch only when it stops.
    var tiltIntent: Bool?
    /// Numbers the flights of the 3D button: an answer about an earlier flight must not clear
    /// the intent of the latest one.
    @ObservationIgnored private var tiltFlights = MapFlight.Tokens()

    /// The 3D button starts a flight to `tilted`: remembers what it asked for, and returns the
    /// flight's token. Call inside the animation that moves the camera, so the label animates too.
    func beginTilt(_ tilted: Bool) -> Int {
        tiltIntent = tilted
        return tiltFlights.next()
    }

    /// The camera settled: the intent ends only when the camera shows what was asked for. A settle
    /// that belongs to an earlier flight has the old pitch and leaves it standing.
    func cameraSettled(_ camera: MapCamera) {
        if let intent = tiltIntent, MapFlight.settled(camera, satisfies: intent) { tiltIntent = nil }
    }

    /// The flight `token` should be over by now. If it is still the latest one (the map never got
    /// to the pitch, a clamp for instance), the button goes back to showing what the map does.
    func tiltTimedOut(_ token: Int) {
        if tiltFlights.isLatest(token) { tiltIntent = nil }
    }
}

extension View {
    /// Presents the 3D venue screen whenever `VenueUI.shared.shows3D` is set. Attached once, above
    /// the tabs, so the map's button and the Profil row both open it, whichever tab is in front.
    func venue3DCover(model: AppModel) -> some View {
        modifier(Venue3DCover(model: model))
    }
}

private struct Venue3DCover: ViewModifier {
    let model: AppModel
    @Bindable private var ui = VenueUI.shared

    func body(content: Content) -> some View {
        content.fullScreenCover(isPresented: $ui.shows3D) {
            if let plan = VenueCatalog.focus(near: model.me.coordinate) {
                Venue3DScreen(model: model, plan: plan) { ui.shows3D = false }
            }
        }
    }
}

/// The 2D / 3D button next to "Eu" and "Toți": a tap tilts the map where it is, to 3D with the
/// buildings in relief, and a second tap lays it flat again (same centre, same distance, same
/// heading: only the pitch changes, see `MapFlight.toggledTilt`). A long press (or the "Vedere 3D"
/// row of Profil) opens the 3D venue screen. On the radar, where there is no camera to tilt, a tap
/// opens the 3D screen.
struct VenueCameraButton: View {
    let model: AppModel
    @Binding var position: MapCameraPosition
    /// The camera as it last settled; `nil` until the map has reported one. What the button shows.
    let camera: MapCamera?
    /// The camera the map has right now, in the middle of a flight or a fling too: what a press
    /// tilts from.
    let liveCamera: () -> MapCamera?
    /// The app is about to move the camera on its own: the screen keeps this window free of
    /// "the person moved the map".
    let onFly: (TimeInterval) -> Void

    @Bindable private var ui = VenueUI.shared

    private var plan: VenuePlan? { VenueCatalog.focus(near: model.me.coordinate) }
    private var isTilted: Bool { ui.tiltIntent ?? camera.map(MapFlight.isTilted) ?? false }

    var body: some View {
        if model.mapView == .map || plan != nil {
            Button {
                if model.mapView == .map { toggleTilt() } else { ui.shows3D = true }
            } label: {
                Group {
                    if model.mapView == .map {
                        Text(isTilted ? Strings.tilt3D : Strings.tilt2D)
                            .font(.footnote.weight(.heavy))
                            .monospacedDigit()
                            .foregroundStyle(isTilted ? BrandTheme.active.onPrimary : Color.primary)
                            .contentTransition(.opacity)
                    } else {
                        Image(systemName: "building.2.fill").foregroundStyle(VenueStyle.text)
                    }
                }
                .frame(width: 22, height: 22)
            }
            .buttonStyle(.ffFloatingCircle(tint: model.mapView == .map && isTilted ? BrandTheme.active.primary : nil))
            .contextMenu {
                if plan != nil {
                    Button { ui.shows3D = true } label: { Label(Strings.venue3D, systemImage: "cube.transparent") }
                }
            }
            .accessibilityLabel(model.mapView == .map ? Strings.tiltLabel : Strings.venue3D)
            .accessibilityValue(model.mapView == .map ? (isTilted ? Strings.tiltOn : Strings.tiltOff) : "")
            .accessibilityHint(model.mapView == .map ? Strings.tiltHint : Strings.venue3DHint)
            .accessibilityAddTraits(model.mapView == .map && isTilted ? .isSelected : [])
            .accessibilityAction(named: Strings.venue3D) { ui.shows3D = true }
            #if DEBUG
            .task { await debugLaunch(plan) }
            #endif
        }
    }

    #if DEBUG
    /// DEBUG screenshots, with `-FFDemoData YES`: `-FFDemoVenueView 3d` opens the 3D screen, `tilt` (or
    /// `camera`) tilts the map in place after 2 s, `tiltlog` also logs the camera before and after,
    /// `flat` and `close` look straight down from 600 m and 260 m over the venue.
    private func debugLaunch(_ plan: VenuePlan?) async {
        let defaults = UserDefaults.standard
        guard defaults.bool(forKey: "FFDemoData"), let mode = defaults.string(forKey: "FFDemoVenueView") else { return }
        try? await Task.sleep(for: .seconds(2))
        switch mode {
        case "3d": ui.shows3D = true
        case "tilt", "camera", "tiltlog": toggleTilt(logging: mode == "tiltlog")
        case "flat", "close":
            guard let plan else { return }
            let center = CLLocationCoordinate2D(latitude: plan.center.latitude, longitude: plan.center.longitude)
            onFly(1)
            position = .camera(MapCamera(centerCoordinate: center, distance: mode == "flat" ? 600 : 260, heading: 0, pitch: 0))
        default: break
        }
    }
    #endif

    /// Tilts the map where it is, or lays it flat again.
    private func toggleTilt(logging: Bool = false) {
        guard let camera = MapFlight.startCamera(live: liveCamera(), settled: camera) else { return }
        // From what the button shows, so a second press in the middle of the lift turns it back.
        let next = MapFlight.tilting(camera, to: !isTilted)
        onFly(MapFlight.duration + 0.3)
        #if DEBUG
        if logging {
            NSLog("FFTilt before distance=%.1f pitch=%.1f heading=%.1f after distance=%.1f pitch=%.1f heading=%.1f",
                  camera.distance, camera.pitch, camera.heading, next.distance, next.pitch, next.heading)
        }
        #endif
        let tilted = MapFlight.isTilted(next)
        let shared = VenueUI.shared
        // The intent is set in the same animation as the move, so the "2D" / "3D" label changes with it.
        let token: Int = withAnimation(MapFlight.animation) {
            position = .camera(next)
            return shared.beginTilt(tilted)
        }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(MapFlight.duration + 0.6))
            shared.tiltTimedOut(token)
        }
    }
}

extension Strings {
    static let tilt2D = "2D"
    static let tilt3D = "3D"
    static let tiltLabel = "Vedere în relief"
    static let tiltOn = "3D, clădirile în relief"
    static let tiltOff = "2D, harta plată"
    static let tiltHint = "Înclină harta pe loc, fără să o îndepărteze. Apasă lung pentru ecranul 3D al locației."
}

/// The credit for the venue plan's outline, for the diagnostics screen: a quiet footer section.
struct VenueCreditSection: View {
    var body: some View {
        if !VenueCatalog.plans.isEmpty {
            Section(Strings.venueCreditTitle) {
                Text(Strings.venueCreditDetail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
