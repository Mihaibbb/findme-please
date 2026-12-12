import FriendFinderKit
import MapKit
import SwiftUI

/// Whether the 3D venue screen is up. Shared so the map's button and the Profil row open the same one.
@MainActor @Observable
final class VenueUI {
    static let shared = VenueUI()
    var shows3D = false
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

/// The building button next to "Eu" and "Toți": a tap flies the map's camera to the venue, tilted
/// for 3D; a long press (or the "Vedere 3D" row of Profil) opens the 3D venue screen. On the
/// radar, where there is no camera to fly, a tap opens the 3D screen.
struct VenueCameraButton: View {
    let model: AppModel
    @Binding var position: MapCameraPosition
    /// The camera was sent away from what it followed: stop following it.
    let onFly: () -> Void

    @Bindable private var ui = VenueUI.shared

    private var plan: VenuePlan? { VenueCatalog.focus(near: model.me.coordinate) }

    var body: some View {
        if let plan {
            Button {
                if model.mapView == .map { fly(to: plan) } else { ui.shows3D = true }
            } label: {
                Image(systemName: "building.2.fill")
                    .foregroundStyle(VenueStyle.text)
                    .frame(width: 22, height: 22)
            }
            .buttonStyle(.ffFloatingCircle())
            .contextMenu {
                Button { ui.shows3D = true } label: { Label(Strings.venue3D, systemImage: "cube.transparent") }
            }
            .accessibilityLabel(model.mapView == .map ? Strings.venueFlyLabel(plan.name) : Strings.venue3D)
            .accessibilityHint(Strings.venue3DHint)
            .accessibilityAction(named: Strings.venue3D) { ui.shows3D = true }
            #if DEBUG
            .task { await debugLaunch(plan) }
            #endif
        }
    }

    #if DEBUG
    /// DEBUG screenshots, with `-FFDemoData YES`: `-FFDemoVenueView 3d` opens the 3D screen, `camera` flies
    /// the tilted camera, `flat` and `close` look straight down from 600 m and 260 m.
    private func debugLaunch(_ plan: VenuePlan) async {
        let defaults = UserDefaults.standard
        guard defaults.bool(forKey: "FFDemoData"), let mode = defaults.string(forKey: "FFDemoVenueView") else { return }
        try? await Task.sleep(for: .seconds(2))
        let center = CLLocationCoordinate2D(latitude: plan.center.latitude, longitude: plan.center.longitude)
        switch mode {
        case "3d": ui.shows3D = true
        case "camera": fly(to: plan)
        case "flat": onFly(); position = .camera(MapCamera(centerCoordinate: center, distance: 600, heading: 0, pitch: 0))
        case "close": onFly(); position = .camera(MapCamera(centerCoordinate: center, distance: 260, heading: 0, pitch: 0))
        default: break
        }
    }
    #endif

    private func fly(to plan: VenuePlan) {
        onFly()
        withAnimation(.easeInOut(duration: 1.2)) {
            position = .camera(VenueCamera.camera(for: plan))
        }
    }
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
