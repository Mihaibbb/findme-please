import FriendFinderKit
import SwiftUI

/// The view that needs no map data: me in the centre, north up, distance rings, the crowd layer,
/// the organizer's places and each friend placed by distance and bearing. Pinch to change the
/// distance of the outer ring.
///
/// Layers, bottom to top: dial, crowd cells, the line, place pins, friends' discs, my dot, then
/// every name label, so no disc and not my dot can cover a name.
struct RadarView: View {
    let me: SelfState
    let heading: HeadingState
    let places: [FriendPlace]
    let spots: [PlaceSpot]
    /// Cells to draw, already without the quiet ones; empty hides the layer.
    let crowdCells: [CrowdCellState]
    let selection: MapSelection?
    let onSelect: (MapSelection?) -> Void
    /// The ladder index the person pinched to; `nil` lets the farthest friend decide.
    @Binding var pinnedScaleIndex: Int?

    /// The index the current pinch started from.
    @State private var pinchStart: Int?

    /// Room outside the outer ring for its label, the "N" and the markers drawn on it.
    private static let margin: CGFloat = 44
    /// The radar never gets smaller than this, even when the card and the panel leave less room:
    /// it then runs under them rather than shrink to nothing.
    static let minimumRadius: CGFloat = 100
    /// Markers are kept at least this far from my dot, along their bearing, so a friend next to
    /// me is never hidden under me.
    static let minimumMarkerDistance: CGFloat = 30

    private var plotted: [FriendPlace] { places.filter { $0.distance != nil } }
    private var autoScaleIndex: Int {
        let farthestFriend = plotted.compactMap(\.distance).max()
        // With no friend to fit, fit the places, so the radar is not empty.
        return RadarGeometry.scaleIndex(fitting: farthestFriend ?? spots.compactMap(\.distance).max())
    }
    private var scaleIndex: Int { pinnedScaleIndex ?? autoScaleIndex }
    private var scale: Double { RadarGeometry.ladder[scaleIndex] }

    var body: some View {
        GeometryReader { proxy in
            let radius = max(Self.minimumRadius, RadarGeometry.radius(in: proxy.size, margin: Self.margin))
            let center = CGPoint(x: proxy.size.width / 2, y: proxy.size.height / 2)
            ZStack {
                // Tapping anywhere but a marker clears the selection, as on the map.
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture { onSelect(nil) }
                    .accessibilityHidden(true)
                dial(radius: radius, center: center)
                if let mine = me.coordinate {
                    if !crowdCells.isEmpty {
                        RadarCrowdLayer(cells: crowdCells, me: mine, scale: scale, radius: radius, center: center)
                    }
                    selectedLine(radius: radius, center: center)
                    ForEach(visibleSpots) { spot in
                        placePin(spot, radius: radius, center: center)
                    }
                    ringLabels(radius: radius, center: center)
                    ForEach(plotted) { place in
                        friend(place, radius: radius, center: center)
                    }
                    // After the discs, so a friend standing next to me never hides where I am.
                    MeMarker(heading: heading)
                        .position(center)
                        .allowsHitTesting(false)
                    labels(radius: radius, center: center)
                } else {
                    Text(Strings.radarNoMyPosition)
                        .font(.callout)
                        .multilineTextAlignment(.center)
                        .padding(12)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                        .frame(maxWidth: radius * 1.6)
                        .position(center)
                }
            }
        }
        .background { Color(.secondarySystemBackground).ignoresSafeArea() }
        .simultaneousGesture(pinch)
        .onChange(of: selection) { _, new in keepInView(new) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Strings.radarLabel(outerRing: Strings.ringLabel(meters: scale)))
        .accessibilityHint(Strings.radarPinchHint)
    }

    /// Places inside the outer ring, and the selected one wherever it is.
    private var visibleSpots: [PlaceSpot] {
        spots.filter { spot in
            guard let distance = spot.distance else { return false }
            return distance <= scale || selection == .place(spot.id)
        }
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
            }
            Text(Strings.northMarker)
                .font(.headline.weight(.heavy))
                .foregroundStyle(.red)
                .position(x: center.x, y: center.y - radius - 16)
        }
        // The ring distances sit close together on a small radar, so they stay small.
        .dynamicTypeSize(...DynamicTypeSize.large)
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }

    /// The ring distances, above the place pins so a pin never hides one, and below the friends. The
    /// label sits on the ring, a little east of south, where it rarely meets a friend.
    private func ringLabels(radius: CGFloat, center: CGPoint) -> some View {
        ZStack {
            ForEach(RadarGeometry.rings(scale: scale), id: \.self) { ring in
                Text(Strings.ringLabel(meters: ring))
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
                    .background(Color(.systemBackground), in: Capsule())
                    .position(RadarGeometry.point(distance: ring, bearing: 160, scale: scale, radius: radius, center: center).point)
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.large)
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }

    /// Where a marker at `distance` and `bearing` is drawn: on the radar, kept off my dot.
    private func spot(distance: Double, bearing: Double, radius: CGFloat, center: CGPoint) -> (point: CGPoint, isBeyond: Bool) {
        let raw = RadarGeometry.point(distance: distance, bearing: bearing, scale: scale, radius: radius, center: center)
        let dx = raw.point.x - center.x
        let dy = raw.point.y - center.y
        guard (dx * dx + dy * dy).squareRoot() < Self.minimumMarkerDistance else { return raw }
        let pushed = RadarGeometry.point(distance: 1, bearing: bearing, scale: 1, radius: Self.minimumMarkerDistance, center: center)
        return (pushed.point, raw.isBeyond)
    }

    private func friend(_ place: FriendPlace, radius: CGFloat, center: CGPoint) -> some View {
        let spot = spot(distance: place.distance ?? 0, bearing: place.bearing ?? 0, radius: radius, center: center)
        return ZStack {
            if spot.isBeyond {
                // A small arrow just outside the ring: this friend is farther than the ring says.
                Image(systemName: "arrowtriangle.up.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(place.currentColor(at: Date()))
                    .rotationEffect(.degrees(place.bearing ?? 0))
                    .position(RadarGeometry.point(
                        distance: 1, bearing: place.bearing ?? 0, scale: 1, radius: radius + 26, center: center
                    ).point)
                    .accessibilityHidden(true)
            }
            Button {
                onSelect(.friend(place.id))
            } label: {
                FriendMarker(place: place, isSelected: selection == .friend(place.id), heading: heading)
            }
            .buttonStyle(.plain)
            .accessibilityHint(spot.isBeyond ? Strings.radarBeyond : "")
            .position(spot.point)
        }
    }

    private func placePin(_ placeSpot: PlaceSpot, radius: CGFloat, center: CGPoint) -> some View {
        let spot = spot(distance: placeSpot.distance ?? 0, bearing: placeSpot.bearing ?? 0, radius: radius, center: center)
        return Button {
            onSelect(.place(placeSpot.id))
        } label: {
            PlacePin(spot: placeSpot, isSelected: selection == .place(placeSpot.id), heading: heading)
        }
        .buttonStyle(.plain)
        .accessibilityHint(spot.isBeyond ? Strings.radarBeyond : "")
        .position(spot.point)
    }

    /// Every friend's name, and the selected place's, above all markers, kept by
    /// `MarkerLabelLayout` off one another, off my dot, off the ring distances (the names win) and
    /// off the place pins, and inside the radar's view.
    private func labels(radius: CGFloat, center: CGPoint) -> some View {
        let ordered = plotted.sorted { (selection == .friend($0.id) ? 1 : 0) < (selection == .friend($1.id) ? 1 : 0) }
        let ringSpots = RadarGeometry.rings(scale: scale).map { ring -> CGRect in
            let spot = RadarGeometry.point(distance: ring, bearing: 160, scale: scale, radius: radius, center: center).point
            let width = CGFloat(Strings.ringLabel(meters: ring).count) * 7 + 12
            return CGRect(x: spot.x - width / 2, y: spot.y - 10, width: width, height: 20)
        }
        let pinRects = visibleSpots.compactMap { placeSpot -> CGRect? in
            let point = spot(distance: placeSpot.distance ?? 0, bearing: placeSpot.bearing ?? 0, radius: radius, center: center).point
            return CGRect(x: point.x - PlacePin.size / 2, y: point.y - PlacePin.size / 2, width: PlacePin.size, height: PlacePin.size)
        }
        return MarkerLabelLayout(
            obstacles: [MarkerLabelLayout.meObstacle(at: center)] + ringSpots, softObstacles: pinRects
        ) {
            ForEach(ordered) { place in
                let point = spot(distance: place.distance ?? 0, bearing: place.bearing ?? 0, radius: radius, center: center).point
                FriendNameLabel(place: place, isSelected: selection == .friend(place.id))
                    .fixedSize()
                    .labelAnchor(point, radius: FriendMarker.labelOffset + 3, isSelected: selection == .friend(place.id))
            }
            if case let .place(id) = selection, let placeSpot = visibleSpots.first(where: { $0.id == id }) {
                let point = spot(distance: placeSpot.distance ?? 0, bearing: placeSpot.bearing ?? 0, radius: radius, center: center).point
                PlaceNameLabel(spot: placeSpot)
                    .fixedSize()
                    .labelAnchor(point, radius: PlacePin.size * 0.6, isSelected: true)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func selectedLine(radius: CGFloat, center: CGPoint) -> some View {
        if let target = selectedTarget {
            let end = spot(distance: target.distance, bearing: target.bearing, radius: radius, center: center).point
            let line = Path { path in
                path.move(to: center)
                path.addLine(to: end)
            }
            ZStack {
                line.stroke(Color(.systemBackground), style: StrokeStyle(lineWidth: 8, lineCap: .round))
                line.stroke(target.color, style: StrokeStyle(lineWidth: 4, lineCap: .butt, dash: [10, 7]))
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    private var selectedTarget: (distance: Double, bearing: Double, color: Color)? {
        switch selection {
        case let .friend(id):
            guard let place = plotted.first(where: { $0.id == id }), let distance = place.distance else { return nil }
            return (distance, place.bearing ?? 0, place.currentColor(at: Date()))
        case let .place(id):
            guard let spot = spots.first(where: { $0.id == id }), let distance = spot.distance else { return nil }
            return (distance, spot.bearing ?? 0, spot.color)
        case nil:
            return nil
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

    /// Something selected beyond the outer ring: zoom out just enough to show it.
    private func keepInView(_ selected: MapSelection?) {
        let distance: Double?
        switch selected {
        case let .friend(id): distance = places.first { $0.id == id }?.distance
        case let .place(id): distance = spots.first { $0.id == id }?.distance
        case nil: distance = nil
        }
        guard let distance else { return }
        let needed = RadarGeometry.scaleIndex(fitting: distance)
        if needed > scaleIndex { pinnedScaleIndex = needed }
    }
}

private struct RadarPreview: View {
    @State private var model = AppModel(finder: DemoFriendFinder(name: "Mihai", inGroup: true, scene: .downtown))
    @State private var pinned: Int?

    var body: some View {
        RadarView(
            me: model.me,
            heading: model.heading,
            places: FriendPlaces.make(friends: model.friends, me: model.me),
            spots: PlaceSpot.make(model.venue, me: model.me),
            crowdCells: CrowdStyle.drawnCells(model.crowd),
            selection: model.selection,
            onSelect: { model.select($0) },
            pinnedScaleIndex: $pinned
        )
    }
}

#Preview("Radar") {
    RadarPreview()
}
