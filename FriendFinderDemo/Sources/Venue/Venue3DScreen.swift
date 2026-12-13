import FriendFinderKit
import SceneKit
import SwiftUI

/// The venue in 3D: the building from its plan, with a roof, a glazed facade, the roads and car parks
/// around it, and me and my friends nearby as small pins, updated live. Rotate with one finger,
/// zoom with two, move with two. Day in the light appearance, night in the dark one.
///
/// Indoors a phone's position can be tens of metres off, so the screen says so, and which hall
/// each friend is in is never claimed here: only where the pin stands.
struct Venue3DScreen: View {
    let model: AppModel
    let plan: VenuePlan
    let onClose: () -> Void

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var colorScheme

    /// People farther than this from the building are left out of the picture, in metres.
    static let reachMeters = 150.0

    var body: some View {
        ZStack {
            Color(uiColor: .systemBackground).ignoresSafeArea()
            VenueSceneView(plan: plan, pins: pins, isActive: scenePhase == .active, night: colorScheme == .dark)
                .ignoresSafeArea()
                .accessibilityElement()
                .accessibilityLabel(Strings.venue3DLabel(plan.name))
                .accessibilityHint(Strings.venue3DHint)
        }
        .overlay(alignment: .top) { header }
        .overlay(alignment: .bottom) { legend }
    }

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 2) {
                Text(plan.name).font(.headline)
                Text(plan.subtitle).font(.subheadline).foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 12)
            Button(Strings.done, action: onClose)
                .buttonStyle(.ffProminent)
                .buttonBorderShape(.capsule)
                .controlSize(.small)
        }
        .padding(12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    private var legend: some View {
        VStack(spacing: 3) {
            Label(Strings.venueIndoorApproximate, systemImage: "info.circle")
                .font(.footnote.weight(.medium))
            if plan.zones.contains(where: \.estimated) {
                Text(Strings.venueZonesEstimated)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Text(Strings.venueCredit)
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    /// Me and every friend with a position within reach of the building.
    private var pins: [VenuePin] {
        let projection = plan.projection
        func pin(id: String, name: String, initials: String, color: UIColor, at coordinate: Coordinate) -> VenuePin? {
            guard plan.distanceToVenue(from: coordinate) <= Self.reachMeters else { return nil }
            let m = projection.metres(coordinate)
            return VenuePin(id: id, name: name, initials: initials, color: color, east: m.east, north: m.north)
        }
        let now = Date()
        var result = FriendPlaces.make(friends: model.friends, me: model.me).compactMap { place -> VenuePin? in
            guard let coordinate = place.mapCoordinate else { return nil }
            return pin(
                id: place.id.description, name: place.name, initials: place.initials,
                color: UIColor(place.currentColor(at: now)), at: coordinate
            )
        }
        if let mine = model.me.coordinate,
           let me = pin(id: "me", name: Strings.venueMeMarker, initials: "", color: .systemBlue, at: mine) {
            result.append(me)
        }
        return result
    }
}

/// The SceneKit view: the scene is built once, then only the pins change.
struct VenueSceneView: UIViewRepresentable {
    let plan: VenuePlan
    let pins: [VenuePin]
    /// False while the app is not in front: drawing stops.
    let isActive: Bool
    /// The dark appearance: a night sky and lit windows.
    let night: Bool

    func makeCoordinator() -> Coordinator { Coordinator(plan: plan) }

    func makeUIView(context: Context) -> SCNView {
        let controller = context.coordinator.controller
        let view = TouchAwareSceneView(frame: .zero)
        view.onTouch = { [weak controller] in controller?.userTouched() }
        view.scene = controller.scene
        view.pointOfView = controller.cameraNode
        view.backgroundColor = .black
        view.allowsCameraControl = true
        view.autoenablesDefaultLighting = false
        view.antialiasingMode = .multisampling4X
        view.preferredFramesPerSecond = 60
        // Nothing moves on its own: draw only when the scene or the camera changes.
        view.rendersContinuously = false
        let controls = view.defaultCameraController
        controls.interactionMode = .orbitTurntable
        controls.target = controller.target
        controls.minimumVerticalAngle = 4
        controls.maximumVerticalAngle = 86
        controls.inertiaEnabled = true
        controller.apply(night: night)
        controller.update(pins: pins)
        #if DEBUG
        view.showsStatistics = VenueSceneDebug.showsStatistics
        if VenueSceneDebug.nudges {
            Task { @MainActor [weak view, weak controller] in
                try? await Task.sleep(for: .seconds(2))
                controller?.userTouched()
                view?.defaultCameraController.rotateBy(x: 1, y: 0)
            }
        }
        #endif
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {
        context.coordinator.controller.apply(night: night)
        context.coordinator.controller.update(pins: pins)
        if isActive { view.play(nil) } else { view.pause(nil) }
    }

    static func dismantleUIView(_ view: SCNView, coordinator: Coordinator) {
        view.pause(nil)
        view.scene = nil
    }

    @MainActor
    final class Coordinator {
        let controller: VenueSceneController

        init(plan: VenuePlan) {
            controller = VenueSceneController(plan: plan)
        }
    }
}

/// An `SCNView` that says when a finger first lands, without taking part in the camera gestures.
final class TouchAwareSceneView: SCNView {
    var onTouch: (@MainActor () -> Void)?

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        onTouch?()
        super.touchesBegan(touches, with: event)
    }
}
