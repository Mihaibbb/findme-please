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

/// The card that replaces the bottom panel while placing: a title, one helper line, the name
/// field with quick suggestions, "Ne vedem aici" and "Renunță". The 32-byte limit of the wire
/// format is kept silently: the field takes no more text and one quiet line says so.
struct MeetingPlacingBar: View {
    let model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Counts the times the field refused text at the limit, for a light haptic.
    @State private var limitHits = 0
    @FocusState private var nameFocused: Bool

    private var placer: MeetingPlacer { model.meeting.placer }
    private var isMap: Bool { model.mapView == .map }
    /// Where the point would go now.
    private var target: Coordinate? { isMap ? placer.center : model.me.coordinate }
    private var atLimit: Bool { placer.name.utf8.count >= MeetingLabel.maxBytes }

    var body: some View {
        @Bindable var placer = placer
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text(Strings.meetingTitle)
                    .font(FFFont.heading(20, relativeTo: .title3))
                    .foregroundStyle(ShellPalette.onHero)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                // The same line gives way to the limit note. While the keyboard is up the helper line
                // is dropped (the flag needs the room); the limit note still shows.
                if !nameFocused || atLimit {
                    Text(atLimit ? Strings.meetingNameLong : (isMap ? Strings.meetingPlacingHintMap : Strings.meetingPlacingHintRadar))
                        .font(.subheadline)
                        .foregroundStyle(ShellPalette.onHeroSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .animation(reduceMotion ? nil : Motion.state, value: atLimit)
                }
            }
            VStack(alignment: .leading, spacing: 12) {
                FFTextField(placeholder: Strings.meetingNamePlaceholder, text: $placer.name, icon: "flag.fill", accessibilityName: Strings.meetingNameFieldLabel, focus: $nameFocused)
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
                        // Screenshots: `-FFDemoPlacingFocus YES` puts the cursor in the name field;
                        // `-FFDemoPlacingType <text>` then types that text one letter at a time,
                        // so the limit is met the way a person meets it.
                        guard UserDefaults.standard.bool(forKey: "FFDemoPlacingFocus") else { return }
                        try? await Task.sleep(for: .milliseconds(900))
                        nameFocused = true
                        guard let typed = UserDefaults.standard.string(forKey: "FFDemoPlacingType") else { return }
                        try? await Task.sleep(for: .milliseconds(600))
                        for letter in typed {
                            placer.name.append(letter)
                            try? await Task.sleep(for: .milliseconds(40))
                        }
                    }
                    #endif
                suggestions
            }
            // With the keyboard up the two buttons share a row, so the card is short enough to leave
            // the flag on the map in view; at large type sizes they stack again.
            ViewThatFits(in: .horizontal) {
                if nameFocused {
                    HStack(spacing: 8) {
                        cancelButton.fixedSize(horizontal: true, vertical: false).padding(.horizontal, 8)
                        placeButton
                    }
                }
                VStack(spacing: 4) {
                    placeButton
                    cancelButton
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, nameFocused ? 16 : 20)
        // The card is dark in every theme, so the field and the keyboard follow the card, not the
        // theme's colour scheme (Beach, Please! runs the light one).
        .environment(\.colorScheme, .dark)
        .animation(reduceMotion ? nil : Motion.state, value: nameFocused)
        .shellCard(radius: 24)
        .shadow(color: .black.opacity(0.35), radius: 14, y: 4)
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
        .accessibilityElement(children: .contain)
    }

    /// Quick names, scrolling sideways: a tap fills the field.
    private var suggestions: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Strings.meetingSuggestions, id: \.self) { suggestion in
                    Button {
                        placer.name = MeetingLabel.clamped(suggestion)
                    } label: {
                        Text(suggestion)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(ShellPalette.onHero)
                            .lineLimit(1)
                            .padding(.horizontal, 14)
                            .frame(minHeight: 44)
                            .overlay(Capsule().strokeBorder(ShellPalette.hairline, lineWidth: 1))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.ffPress)
                    .accessibilityLabel(Strings.meetingSuggestionLabel(suggestion))
                }
            }
            .padding(.horizontal, 20)
        }
        // The chips scroll to the card's edges, not only to its padding.
        .padding(.horizontal, -20)
    }

    private var cancelButton: some View {
        Button(action: { placer.cancel() }) {
            Text(Strings.meetingPlacingCancel)
                .font(FFFont.heading(15, relativeTo: .subheadline))
                .foregroundStyle(ShellPalette.onHero)
                .frame(maxWidth: .infinity, minHeight: 48)
                .contentShape(Rectangle())
        }
        .buttonStyle(.ffPress)
    }

    private var placeButton: some View {
        Button(action: confirm) {
            Label(Strings.meetingPlaceHere, systemImage: "flag.fill")
                .font(FFFont.heading(17, relativeTo: .headline))
                .foregroundStyle(BrandTheme.active.onPrimary)
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, minHeight: 56)
                .padding(.horizontal, 16)
                .background(BrandTheme.active.primary, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.ffPress)
        .disabled(target == nil)
        .opacity(target == nil ? 0.45 : 1)
    }

    /// Sets the point at the map's centre (at my position on the radar) and selects it, so its
    /// card shows.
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
    static let meetingPlacingHintMap = "Mută harta sub steag și dă-i un nume."
    static let meetingPlacingHintRadar = "Punctul se pune acolo unde ești acum."
    static let meetingPlaceHere = "Ne vedem aici"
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
