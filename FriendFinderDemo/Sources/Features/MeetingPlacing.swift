import FriendFinderKit
import MapKit
import Observation
import SwiftUI

// Placing the meeting point the way a ride-hailing app picks a pickup spot: a pin fixed at the
// centre of the map, the person moves the MAP under it, and the point is the camera's centre.
// The coordinate always comes from the camera (`onMapCameraChange`), never from converting a
// screen point, which can fail.

/// A request to bring the map's centre to a place, with a number so the same place can be asked
/// for twice.
struct MeetingRecenter: Equatable {
    let id: Int
    let coordinate: Coordinate
}

/// The placing mode: whether it is on, where the map's centre is, and the name typed so far.
/// Owned by `MeetingCenter`, which the map and the radar already reach through the environment.
@MainActor @Observable
final class MeetingPlacer {
    /// The pin is up and the bottom panel is replaced by the placing bar.
    private(set) var isPlacing = false
    /// The map is moving under the pin: the pin is lifted until it settles.
    private(set) var isMoving = false
    /// The centre of the map, from its camera; `nil` until the camera has reported once.
    private(set) var center: Coordinate?
    /// Asks the map to bring `coordinate` to the centre; the map screen carries it out.
    private(set) var recenter: MeetingRecenter?
    /// The name field.
    var name = ""

    /// Enters placing mode. With `spot` the pin is already there (a long press): the map is asked
    /// to bring it to the centre. Without, the map stays where it is, or the map screen moves it
    /// to my position first.
    func begin(at spot: Coordinate? = nil) {
        guard !isPlacing else {
            if let spot { move(to: spot) }
            return
        }
        name = ""
        isMoving = false
        isPlacing = true
        if let spot { move(to: spot) }
    }

    /// Brings the map's centre to `coordinate`.
    func move(to coordinate: Coordinate) {
        center = coordinate
        recenter = MeetingRecenter(id: (recenter?.id ?? 0) &+ 1, coordinate: coordinate)
    }

    /// Leaves placing mode without setting anything.
    func cancel() {
        guard isPlacing else { return }
        isPlacing = false
        isMoving = false
        dropTask?.cancel()
        name = ""
    }

    /// The camera moves (called for every frame while it does).
    func cameraMoved(to coordinate: CLLocationCoordinate2D) {
        center = Coordinate(latitude: coordinate.latitude, longitude: coordinate.longitude)
        guard isPlacing else { return }
        if !isMoving { isMoving = true }
        // The end of the move normally comes from `cameraSettled`; this is the safety net for a
        // last frame that arrives after it, which would leave the pin up.
        dropTask?.cancel()
        dropTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            self?.isMoving = false
        }
    }

    /// The camera came to rest.
    func cameraSettled(at coordinate: CLLocationCoordinate2D) {
        center = Coordinate(latitude: coordinate.latitude, longitude: coordinate.longitude)
        dropTask?.cancel()
        if isMoving { isMoving = false }
    }

    @ObservationIgnored private var dropTask: Task<Void, Never>?
}

// MARK: Pin

/// The pin at the centre of the map. Its foot is the map's centre; while the map moves it is
/// lifted off the ground and its shadow shrinks, when the map settles it drops.
struct MeetingPinOverlay: View {
    let placer: MeetingPlacer
    /// How far the map's centre lies below the middle of this view, in points.
    var centerOffset: CGFloat = 0

    private static let lift: CGFloat = 16

    var body: some View {
        let lifted = placer.isMoving
        ZStack {
            Ellipse()
                .fill(.black.opacity(lifted ? 0.18 : 0.35))
                .frame(width: lifted ? 7 : 12, height: lifted ? 3 : 5)
                .blur(radius: 1)
            MeetingFlag(label: nil, isSelected: false)
                .offset(y: -MeetingFlag.size.height / 2 - (lifted ? Self.lift : 0))
        }
        .offset(y: centerOffset)
        .animation(.easeOut(duration: 0.18), value: lifted)
        .sensoryFeedback(.impact(weight: .light), trigger: lifted) { old, new in old && !new }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: Plus button

/// The round "+" among the map's floating controls. With no point it starts placing mode; with
/// one it shows the flag and opens the point's card.
struct MeetingPlusButton: View {
    let model: AppModel
    let onPlace: () -> Void

    var body: some View {
        let hasPoint = model.meeting.point != nil
        // On the radar the point goes where I am, so there must be a position.
        let canPlace = model.mapView == .map || model.me.coordinate != nil
        Button {
            if hasPoint { model.meeting.select() } else { onPlace() }
        } label: {
            Image(systemName: hasPoint ? "flag.fill" : "plus")
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(hasPoint ? MeetingStyle.color : Color.primary)
                .frame(width: 22, height: 22)
        }
        .buttonStyle(.ffFloatingCircle())
        .disabled(!hasPoint && !canPlace)
        .accessibilityLabel(hasPoint ? Strings.meetingOpenLabel : Strings.meetingPlusLabel)
        .accessibilityHint(hasPoint ? "" : (canPlace ? Strings.meetingPlusHint : Strings.meetingNoPosition))
    }
}

// MARK: Bar

/// The bar that replaces the bottom panel while placing: the name, the distance from me, "Pune
/// punctul aici" and "Renunță".
struct MeetingPlacingBar: View {
    let model: AppModel
    @Environment(\.dynamicTypeSize) private var typeSize

    /// Counts the times the field refused text at the limit, for a light haptic.
    @State private var limitHits = 0
    @FocusState private var nameFocused: Bool

    private var placer: MeetingPlacer { model.meeting.placer }
    private var isMap: Bool { model.mapView == .map }
    /// Where the point would go now.
    private var target: Coordinate? { isMap ? placer.center : model.me.coordinate }
    private var distance: Double? {
        guard isMap, let me = model.me.coordinate, let center = placer.center else { return nil }
        return Geo.distanceMeters(from: me, to: center)
    }

    var body: some View {
        @Bindable var placer = placer
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(Strings.meetingPlacingTitle)
                    .font(.title3.bold())
                    .accessibilityAddTraits(.isHeader)
                if let distance {
                    Text(Strings.meetingFromMe(meters: distance))
                        .font(.headline)
                        .monospacedDigit()
                } else {
                    Text(isMap ? Strings.meetingPlacingHintMap : Strings.meetingPlacingHintRadar)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            // The limit is kept silently: the field stops taking text, with a light tap.
            FFTextField(placeholder: Strings.meetingNamePlaceholder, text: $placer.name, icon: "flag.fill", focus: $nameFocused)
                .submitLabel(.done)
                .onChange(of: placer.name) { _, new in
                    let clamped = MeetingLabel.clamped(new)
                    if clamped != new {
                        placer.name = clamped
                        limitHits += 1
                    }
                }
                .sensoryFeedback(.impact(weight: .light), trigger: limitHits)
                #if DEBUG
                .task {
                    // Screenshots: `-FFDemoPlacingFocus YES` puts the cursor in the name field.
                    guard UserDefaults.standard.bool(forKey: "FFDemoPlacingFocus") else { return }
                    try? await Task.sleep(for: .milliseconds(900))
                    nameFocused = true
                }
                #endif
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { cancelButton; placeButton }
                VStack(spacing: 10) { placeButton; cancelButton }
            }
        }
        .padding(typeSize.isAccessibilitySize ? 12 : 16)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
        .shadow(color: .black.opacity(0.18), radius: 10, y: 3)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
        .accessibilityElement(children: .contain)
    }

    private var cancelButton: some View {
        Button(action: { placer.cancel() }) {
            Text(Strings.meetingPlacingCancel).lineLimit(1).fixedSize()
        }
        .buttonStyle(.ffGlass)
    }

    private var placeButton: some View {
        Button(action: confirm) {
            Text(Strings.meetingPlaceHere)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.ffProminent)
        .disabled(target == nil)
    }

    /// Sets the point at the map's centre (at my position on the radar) and selects it, so its
    /// card shows. The button's own light haptic is the confirmation.
    private func confirm() {
        guard let target else { return }
        let label = MeetingLabel.normalized(placer.name)
        placer.cancel()
        model.meeting.setAndSelect(target, label: label)
    }
}

// MARK: Strings

extension Strings {
    static let meetingPlusLabel = "Pune punct de întâlnire"
    static let meetingPlusHint = "Pornește alegerea locului pe hartă."
    static let meetingOpenLabel = "Deschide punctul de întâlnire"
    static let meetingPlacingTitle = "Unde ne vedem?"
    static let meetingPlacingHintMap = "Mută harta până când pinul e la locul potrivit."
    static let meetingPlacingHintRadar = "Punctul se pune acolo unde ești acum."
    static func meetingFromMe(meters: Double) -> String { "la \(distance(meters: meters)) de tine" }
    static let meetingPlaceHere = "Pune punctul aici"
    static let meetingPlacingCancel = "Renunță"
}

// MARK: Model

extension AppModel {
    /// Enters placing mode on the map tab: the panel and any card give way to the bar. With `spot`
    /// (a long press, or my position) the map brings it to the centre; without, the map stays.
    func startPlacing(at spot: Coordinate? = nil) {
        guard status.group != nil else { return }
        meeting.deselect()
        select(nil)
        panelExpanded = false
        selectedTab = .map
        path = []
        meeting.placer.begin(at: spot)
    }
}

extension MeetingPlacer {
    /// The rectangle to show with `coordinate` at its centre: the size of what is on screen now
    /// (`current`), or 500 m across when that is unknown or wider than 1.5 km, since a spot cannot
    /// be picked from a city-wide view.
    static func rect(centeredOn coordinate: Coordinate, current: MKMapRect?) -> MKMapRect {
        let middle = MapFraming.point(coordinate)
        let perMeter = MKMapPointsPerMeterAtLatitude(coordinate.latitude)
        var width = MapFraming.defaultMeMeters * perMeter
        var height = width
        if let current, current.width > 0, current.height > 0, current.width <= 1500 * perMeter {
            width = current.width
            height = current.height
        }
        return MKMapRect(x: middle.x - width / 2, y: middle.y - height / 2, width: width, height: height)
    }
}
