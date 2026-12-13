import FriendFinderKit
import SwiftUI

/// A round avatar: initials on the friend's colour, or grey with a dashed ring when the position
/// is old or missing. Used by the markers and by the rows of the panel.
struct AvatarDisc: View {
    let initials: String
    let color: Color
    let isOld: Bool
    var size: CGFloat = 38

    var body: some View {
        ZStack {
            Circle().fill(isOld ? Color.gray : color)
            Text(initials)
                .font(.system(size: size * 0.4, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .minimumScaleFactor(0.5)
                .lineLimit(1)
                .padding(size * 0.1)
            if isOld {
                Circle().strokeBorder(.white, style: StrokeStyle(lineWidth: size * 0.065, dash: [4, 3]))
            } else {
                Circle().strokeBorder(.white, lineWidth: size * 0.08)
            }
        }
        // A fixed size, not scaled with the text: a bigger disc would hide the map it marks.
        .frame(width: size, height: size)
    }
}

/// A friend on the map or the radar: the avatar disc alone. The name goes in a separate layer
/// above every disc (`FriendNameLabel`), so no disc ever hides a name, and kept off my dot. The
/// disc's centre is the view's centre.
struct FriendMarker: View {
    let place: FriendPlace
    let isSelected: Bool
    /// My heading, read only by the VoiceOver label, so a turn does not redraw the disc.
    let heading: HeadingState

    static let discSize: CGFloat = 38
    /// What the disc covers on screen, selected ring included, for the label layout.
    static let footprint: CGFloat = 44
    /// From the disc's centre to the nearest edge of its name label, selected disc included.
    static let labelOffset: CGFloat = 25

    var body: some View {
        FreshnessTimeline(updatedAt: place.friend.updatedAt) { now in
            let freshness = place.friend.freshness(at: now)
            let isOld = freshness == .old || freshness == nil
            AvatarDisc(initials: place.initials, color: place.color, isOld: isOld, size: Self.discSize)
                .background {
                    if isSelected {
                        Circle()
                            .fill((isOld ? Color.gray : place.color).opacity(0.3))
                            .padding(-9)
                    }
                }
                .overlay { FreshnessRing(color: place.color, freshness: freshness) }
                .scaleEffect(isSelected ? 1.15 : 1)
                .shadow(color: .black.opacity(0.3), radius: 3, y: 1)
                .opacity(freshness == .recent ? 0.9 : 1)
                .animation(.easeOut(duration: 0.2), value: isSelected)
                .modifier(FriendAccessibility(place: place, heading: heading, now: now, isSelected: isSelected))
        }
    }
}

/// The ring around a friend's disc that fades as her position ages: the friend's colour, solid
/// while the position is live, half as strong when it is minutes old, none when it is old (the
/// disc itself is grey and dashed then). Stays inside the disc's footprint, so the labels keep
/// their places.
struct FreshnessRing: View {
    let color: Color
    let freshness: Freshness?

    var body: some View {
        switch freshness {
        case .live:
            Circle().strokeBorder(color, lineWidth: 2.5).padding(-3)
        case .recent:
            Circle().strokeBorder(color.opacity(0.45), lineWidth: 2.5).padding(-3)
        case .old, nil:
            EmptyView()
        }
    }
}

/// The VoiceOver label of a friend's marker or row. Reads the heading in its own body, so only
/// this modifier is evaluated again when the phone turns.
struct FriendAccessibility: ViewModifier {
    let place: FriendPlace
    let heading: HeadingState
    let now: Date
    let isSelected: Bool

    func body(content: Content) -> some View {
        content
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(place.accessibilityLabel(heading: heading.degrees, now: now))
            .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

/// A friend's name and distance in a capsule, drawn by its disc in the layer above all discs, and
/// below my marker. Old or missing positions get a dashed outline, like the disc.
struct FriendNameLabel: View {
    let place: FriendPlace
    let isSelected: Bool

    var body: some View {
        FreshnessTimeline(updatedAt: place.friend.updatedAt) { now in
            let freshness = place.friend.freshness(at: now)
            HStack(spacing: 4) {
                Text(place.name).fontWeight(.semibold)
                if let distance = place.distanceText {
                    Text(distance).foregroundStyle(.secondary)
                }
            }
            .font(.caption)
            .lineLimit(1)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(.regularMaterial, in: Capsule())
            .overlay {
                if freshness == .old || freshness == nil {
                    Capsule().strokeBorder(.gray, style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
                } else if isSelected {
                    Capsule().strokeBorder(place.color, lineWidth: 1.5)
                }
            }
            .opacity(freshness == .recent ? 0.85 : 1)
        }
        .fixedSize()
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}

/// Me: a blue dot with a white ring, a cone toward where the phone points when there is a heading,
/// and "Tu" under it. The dot's centre is the view's centre. North is up, unless the map is turned.
struct MeMarker: View {
    let heading: HeadingState
    /// How far the map is turned from north, so the cone still points where the phone points.
    var mapRotation: Double = 0
    /// "poziție aproximativă, de la Ana" while my position is a friend's (`AppModel.myPositionNote`).
    @Environment(\.myPositionNote) private var approximateNote

    /// What the dot and "Tu" cover around the dot's centre, at the largest text size the label
    /// allows. Name labels are kept out of it (`LabelPlacement`).
    nonisolated static func occupiedRect(center: CGPoint) -> CGRect {
        CGRect(x: center.x - 22, y: center.y - 13, width: 44, height: 50)
    }

    var body: some View {
        ZStack {
            HeadingConeView(heading: heading, mapRotation: mapRotation)
            Circle()
                .fill(BrandTheme.active.me)
                .frame(width: 20, height: 20)
                .overlay { Circle().strokeBorder(.white, lineWidth: 3.5) }
                .shadow(color: .black.opacity(0.35), radius: 3, y: 1)
            Text(approximateNote == nil ? Strings.meMarker : Strings.meMarkerApproximate)
                .font(.caption2.weight(.bold))
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(.regularMaterial, in: Capsule())
                .offset(y: 24)
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        }
        .frame(width: 120, height: 120)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(approximateNote.map(Strings.meMarkerApproximateLabel(note:)) ?? Strings.meMarkerLabel)
    }
}

private struct MyPositionNoteKey: EnvironmentKey {
    static let defaultValue: String? = nil
}

extension EnvironmentValues {
    /// Set once at the root: the words for a borrowed position, nil while my position is my own.
    var myPositionNote: String? {
        get { self[MyPositionNoteKey.self] }
        set { self[MyPositionNoteKey.self] = newValue }
    }
}

/// The cone alone, the only part of my marker that redraws when the phone turns.
///
/// It is driven by ONE continuous angle: the filtered heading less the map's rotation. The two are
/// joined before they are unwrapped, so the map's own wrap at north (359 to 1, in heading-up mode)
/// and the phone's never spin the cone round.
private struct HeadingConeView: View {
    let heading: HeadingState
    let mapRotation: Double
    @State private var angle: Double?

    var body: some View {
        let net = heading.continuous.map { $0 - mapRotation }
        ZStack {
            if let angle {
                HeadingCone()
                    .fill(
                        RadialGradient(
                            colors: [BrandTheme.active.me.opacity(0.55), BrandTheme.active.me.opacity(0)],
                            center: .center, startRadius: 6, endRadius: 58
                        )
                    )
                    .rotationEffect(.degrees(angle))
                    .animation(.easeOut(duration: 0.2), value: angle)
            }
        }
        .onChange(of: net, initial: true) { _, new in
            guard let new else {
                angle = nil
                return
            }
            angle = HeadingFilter.unwrapped(previous: angle ?? new, next: new)
        }
    }
}

/// A 70° wedge pointing up from the centre of its frame.
private struct HeadingCone: Shape {
    func path(in rect: CGRect) -> Path {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let radius = min(rect.width, rect.height) / 2
        var path = Path()
        path.move(to: center)
        path.addArc(center: center, radius: radius, startAngle: .degrees(-90 - 35), endAngle: .degrees(-90 + 35), clockwise: false)
        path.closeSubpath()
        return path
    }
}

#Preview("Marcaje") {
    let now = Date()
    let me = SelfState(coordinate: Coordinate(latitude: 44.4355, longitude: 26.1025))
    let friends = [
        FriendState(id: FriendID(rawValue: 1), name: "Ana", coordinate: Coordinate(latitude: 44.436, longitude: 26.103),
                    updatedAt: now, source: .bluetooth, battery: nil, accuracyMeters: 5, isPaused: false),
        FriendState(id: FriendID(rawValue: 2), name: "Radu Ion", coordinate: Coordinate(latitude: 44.433, longitude: 26.1),
                    updatedAt: now.addingTimeInterval(-300), source: .bridge, battery: nil, accuracyMeters: 5, isPaused: false),
        FriendState(id: FriendID(rawValue: 3), name: "Cristi", coordinate: Coordinate(latitude: 44.44, longitude: 26.09),
                    updatedAt: now.addingTimeInterval(-3000), source: .internet, battery: nil, accuracyMeters: 5, isPaused: false),
    ]
    let places = FriendPlaces.make(friends: friends, me: me)
    let heading = HeadingState(degrees: 30)
    return VStack(spacing: 24) {
        MeMarker(heading: heading)
        HStack(spacing: 16) {
            ForEach(places) { place in
                VStack(spacing: 6) {
                    FriendMarker(place: place, isSelected: place.id == places.first?.id, heading: heading)
                    FriendNameLabel(place: place, isSelected: place.id == places.first?.id)
                }
            }
        }
    }
    .padding()
    .background(Color(.systemGray6))
}
