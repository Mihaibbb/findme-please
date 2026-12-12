import FriendFinderKit
import SwiftUI

/// A friend on the map or the radar: a coloured disc with initials, and the name with the distance
/// under it. Live positions are in full colour, recent ones faded, old ones grey with a dashed
/// outline. The disc's centre is the view's centre, so the view can be anchored at its middle.
struct FriendMarker: View {
    let place: FriendPlace
    let isSelected: Bool
    /// My heading, for the direction in the VoiceOver label.
    let heading: Double?

    /// Fixed, not scaled with the text size: a bigger disc would hide the map it marks. The
    /// label grows with the text size, up to a cap.
    private let discSize = 38.0

    var body: some View {
        FreshnessTimeline(updatedAt: place.friend.updatedAt) { now in
            let freshness = place.friend.freshness(at: now)
            VStack(spacing: 3) {
                // An invisible copy of the label balances the real one, keeping the disc centred.
                label(freshness: freshness).hidden()
                disc(freshness: freshness)
                label(freshness: freshness)
            }
            .opacity(freshness == .recent ? 0.6 : 1)
            .animation(.easeOut(duration: 0.2), value: isSelected)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(place.accessibilityLabel(heading: heading, now: now))
            .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private func disc(freshness: Freshness?) -> some View {
        let isOld = freshness == .old || freshness == nil
        return ZStack {
            Circle().fill(isOld ? Color.gray : place.color)
            Text(place.initials)
                .font(.system(size: discSize * 0.4, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .minimumScaleFactor(0.5)
                .lineLimit(1)
                .padding(4)
            if isOld {
                Circle().strokeBorder(.white, style: StrokeStyle(lineWidth: 2.5, dash: [4, 3]))
            } else {
                Circle().strokeBorder(.white, lineWidth: 3)
            }
        }
        .frame(width: discSize, height: discSize)
        .background {
            if isSelected {
                Circle()
                    .fill((isOld ? Color.gray : place.color).opacity(0.3))
                    .padding(-9)
            }
        }
        .scaleEffect(isSelected ? 1.15 : 1)
        .shadow(color: .black.opacity(0.3), radius: 3, y: 1)
    }

    private func label(freshness: Freshness?) -> some View {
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
            }
        }
    }
}

/// Me: a blue dot with a white ring, a cone toward where the phone points when there is a heading,
/// and "Tu" under it. The dot's centre is the view's centre. North is up.
struct MeMarker: View {
    let heading: Double?

    @State private var unwrappedHeading: Double

    init(heading: Double?) {
        self.heading = heading
        _unwrappedHeading = State(initialValue: heading ?? 0)
    }

    var body: some View {
        ZStack {
            if heading != nil {
                HeadingCone()
                    .fill(
                        RadialGradient(
                            colors: [.blue.opacity(0.55), .blue.opacity(0)],
                            center: .center, startRadius: 6, endRadius: 58
                        )
                    )
                    .rotationEffect(.degrees(unwrappedHeading))
                    .animation(.easeOut(duration: 0.3), value: unwrappedHeading)
            }
            Circle()
                .fill(.blue)
                .frame(width: 20, height: 20)
                .overlay { Circle().strokeBorder(.white, lineWidth: 3.5) }
                .shadow(color: .black.opacity(0.35), radius: 3, y: 1)
            Text(Strings.meMarker)
                .font(.caption2.weight(.bold))
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(.regularMaterial, in: Capsule())
                .offset(y: 24)
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        }
        .frame(width: 120, height: 120)
        .onChange(of: heading) { _, new in
            guard let new else { return }
            unwrappedHeading = CompassArrow.unwrapped(previous: unwrappedHeading, next: new)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Strings.meMarkerLabel)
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
    let me = SelfState(coordinate: Coordinate(latitude: 44.4355, longitude: 26.1025), headingDegrees: 30)
    let friends = [
        FriendState(id: FriendID(rawValue: 1), name: "Ana", coordinate: Coordinate(latitude: 44.436, longitude: 26.103),
                    updatedAt: now, source: .bluetooth, battery: nil, accuracyMeters: 5, isPaused: false),
        FriendState(id: FriendID(rawValue: 2), name: "Radu Ion", coordinate: Coordinate(latitude: 44.433, longitude: 26.1),
                    updatedAt: now.addingTimeInterval(-300), source: .bridge, battery: nil, accuracyMeters: 5, isPaused: false),
        FriendState(id: FriendID(rawValue: 3), name: "Cristi", coordinate: Coordinate(latitude: 44.44, longitude: 26.09),
                    updatedAt: now.addingTimeInterval(-3000), source: .internet, battery: nil, accuracyMeters: 5, isPaused: false),
    ]
    let places = FriendPlaces.make(friends: friends, me: me)
    return VStack(spacing: 24) {
        MeMarker(heading: 30)
        HStack(spacing: 16) {
            ForEach(places) { place in
                FriendMarker(place: place, isSelected: place.id == places.first?.id, heading: 30)
            }
        }
    }
    .padding()
    .background(Color(.systemGray6))
}
