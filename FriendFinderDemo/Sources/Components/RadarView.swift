import FriendFinderKit
import SwiftUI

/// The view that needs no map data: me in the centre, north up, distance rings, and each friend
/// placed by distance and bearing. Pinch to change the distance of the outer ring.
struct RadarView: View {
    let me: SelfState
    let places: [FriendPlace]
    @Binding var selection: FriendID?
    /// The ladder index the person pinched to; `nil` lets the farthest friend decide.
    @Binding var pinnedScaleIndex: Int?

    /// The index the current pinch started from.
    @State private var pinchStart: Int?

    /// Room outside the outer ring for its label, the "N" and the markers drawn on it.
    private static let margin: CGFloat = 44

    private var plotted: [FriendPlace] { places.filter { $0.distance != nil } }
    private var autoScaleIndex: Int { RadarGeometry.scaleIndex(fitting: plotted.compactMap(\.distance).max()) }
    private var scaleIndex: Int { pinnedScaleIndex ?? autoScaleIndex }
    private var scale: Double { RadarGeometry.ladder[scaleIndex] }

    var body: some View {
        GeometryReader { proxy in
            let radius = RadarGeometry.radius(in: proxy.size, margin: Self.margin)
            let center = CGPoint(x: proxy.size.width / 2, y: proxy.size.height / 2)
            ZStack {
                // Tapping anywhere but a friend clears the selection, as on the map.
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture { selection = nil }
                    .accessibilityHidden(true)
                dial(radius: radius, center: center)
                if me.coordinate == nil {
                    Text(Strings.radarNoMyPosition)
                        .font(.callout)
                        .multilineTextAlignment(.center)
                        .padding(12)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                        .frame(maxWidth: radius * 1.6)
                        .position(center)
                } else {
                    selectedLine(radius: radius, center: center)
                    ForEach(plotted) { place in
                        friend(place, radius: radius, center: center)
                    }
                    // Last, so a friend standing next to me never hides where I am.
                    MeMarker(heading: me.headingDegrees)
                        .position(center)
                        .allowsHitTesting(false)
                }
            }
        }
        .background { Color(.secondarySystemBackground).ignoresSafeArea() }
        .simultaneousGesture(pinch)
        .onChange(of: selection) { _, id in keepInView(id) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Strings.radarLabel(outerRing: Strings.ringLabel(meters: scale)))
        .accessibilityHint(Strings.radarPinchHint)
    }

    // MARK: Drawing

    private func dial(radius: CGFloat, center: CGPoint) -> some View {
        let rings = RadarGeometry.rings(scale: scale)
        return ZStack {
            Circle()
                .fill(Color(.systemBackground))
                .frame(width: radius * 2, height: radius * 2)
                .position(center)
            ForEach(rings, id: \.self) { ring in
                let r = radius * RadarGeometry.radialFraction(distance: ring, scale: scale)
                Circle()
                    .stroke(Color.secondary.opacity(ring == scale ? 0.6 : 0.3), lineWidth: ring == scale ? 2 : 1)
                    .frame(width: r * 2, height: r * 2)
                    .position(center)
                // The label sits on the ring, a little east of south, where it rarely meets a friend.
                Text(Strings.ringLabel(meters: ring))
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
                    .background(Color(.systemBackground), in: Capsule())
                    .position(RadarGeometry.point(distance: ring, bearing: 160, scale: scale, radius: radius, center: center).point)
            }
            Text(Strings.northMarker)
                .font(.headline.weight(.heavy))
                .foregroundStyle(.red)
                .position(x: center.x, y: center.y - radius - 16)
        }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }

    private func friend(_ place: FriendPlace, radius: CGFloat, center: CGPoint) -> some View {
        let spot = RadarGeometry.point(
            distance: place.distance ?? 0, bearing: place.bearing ?? 0, scale: scale, radius: radius, center: center
        )
        return ZStack {
            if spot.isBeyond {
                // A small arrow just outside the ring: this friend is farther than the ring says.
                Image(systemName: "arrowtriangle.up.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(place.color)
                    .rotationEffect(.degrees(place.bearing ?? 0))
                    .position(RadarGeometry.point(
                        distance: 1, bearing: place.bearing ?? 0, scale: 1, radius: radius + 26, center: center
                    ).point)
                    .accessibilityHidden(true)
            }
            Button {
                selection = place.id
            } label: {
                FriendMarker(place: place, isSelected: selection == place.id, heading: me.headingDegrees)
            }
            .buttonStyle(.plain)
            .accessibilityHint(spot.isBeyond ? Strings.radarBeyond : "")
            .position(spot.point)
        }
    }

    @ViewBuilder
    private func selectedLine(radius: CGFloat, center: CGPoint) -> some View {
        if let id = selection, let place = plotted.first(where: { $0.id == id }), let distance = place.distance {
            let end = RadarGeometry.point(distance: distance, bearing: place.bearing ?? 0, scale: scale, radius: radius, center: center).point
            let line = Path { path in
                path.move(to: center)
                path.addLine(to: end)
            }
            ZStack {
                line.stroke(Color(.systemBackground), style: StrokeStyle(lineWidth: 8, lineCap: .round))
                line.stroke(place.color, style: StrokeStyle(lineWidth: 4, lineCap: .butt, dash: [10, 7]))
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    // MARK: Scale

    private var pinch: some Gesture {
        MagnifyGesture()
            .onChanged { value in
                let start = pinchStart ?? scaleIndex
                pinchStart = start
                let next = RadarGeometry.scaleIndex(afterPinch: value.magnification, from: start)
                if next != scaleIndex { pinnedScaleIndex = next }
            }
            .onEnded { _ in pinchStart = nil }
    }

    /// A friend selected while the person zoomed in past them: zoom out just enough to show them.
    private func keepInView(_ id: FriendID?) {
        guard let pinned = pinnedScaleIndex, let id,
              let distance = places.first(where: { $0.id == id })?.distance else { return }
        let needed = RadarGeometry.scaleIndex(fitting: distance)
        if needed > pinned { pinnedScaleIndex = needed }
    }
}

private struct RadarPreview: View {
    @State private var model = AppModel(finder: DemoFriendFinder(name: "Mihai", inGroup: true, scene: .downtown))
    @State private var pinned: Int?

    var body: some View {
        RadarView(
            me: model.me,
            places: FriendPlaces.make(friends: model.friends, me: model.me),
            selection: $model.selectedFriend,
            pinnedScaleIndex: $pinned
        )
    }
}

#Preview("Radar") {
    RadarPreview()
}
