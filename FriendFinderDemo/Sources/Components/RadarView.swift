import FriendFinderKit
import SwiftUI

/// The view that needs no map data: me in the centre, north up, distance rings, the crowd layer,
/// the organizer's places and each friend placed by distance and bearing. Pinch to change the
/// distance of the outer ring.
///
/// Layers, bottom to top: dial, crowd cells, the line, place pins, friends' discs, every name
/// label, then my dot and "Tu". No disc covers a name, and the names are laid out around my dot
/// (`NameLabelLayout`), so I can always find myself.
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
    /// The scale was pinned only to show what is selected, not by a pinch: clearing the
    /// selection gives the scale back to the friends.
    @State private var pinnedForSelection = false

    /// Room outside the outer ring for its label, the "N" and the markers drawn on it.
    private static let margin: CGFloat = 44
    /// The radar never gets smaller than this, even when the card and the panel leave less room:
    /// it then runs under them rather than shrink to nothing.
    static let minimumRadius: CGFloat = 100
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
                    VenueRadarLayer(me: mine, scale: scale, radius: radius, center: center)
                    if !crowdCells.isEmpty {
                        RadarCrowdLayer(cells: crowdCells, me: mine, scale: scale, radius: radius, center: center)
                    }
                    selectedLine(radius: radius, center: center)
                    MeetingPointRadarLayer(me: mine, scale: scale, radius: radius, origin: center)
                    ForEach(visibleSpots) { spot in
                        placePin(spot, radius: radius, center: center)
                    }
                    friends(layout(radius: radius, center: center), radius: radius, center: center)
                    ringLabels(radius: radius, center: center)
                    labels(radius: radius, center: center)
                    // After the discs and the names, so nothing ever hides where I am.
                    MeMarker(heading: heading)
                        .position(center)
                        .allowsHitTesting(false)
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

    /// The distance of each ring, drawn above the markers so a pin never covers it. It sits on
    /// the ring, a little east of south, where it rarely meets a friend.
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
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }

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
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }

    /// Where a marker at `distance` and `bearing` is drawn: on the radar, kept clear of my dot and
    /// my "Tu" (`NearMe`). `trueCenter` is where it really is, for the leader of a moved marker.
    private func spot(
        distance: Double, bearing: Double, radius: CGFloat, center: CGPoint, discRadius: CGFloat = FriendMarker.discSize / 2
    ) -> (point: CGPoint, isBeyond: Bool, clearance: NearMe.Clearance, trueCenter: CGPoint) {
        let raw = RadarGeometry.point(distance: distance, bearing: bearing, scale: scale, radius: radius, center: center)
        let clearance = NearMe.cleared(marker: raw.point, me: center, radius: discRadius, fallbackBearing: bearing)
        return (clearance.point, raw.isBeyond, clearance, raw.point)
    }

    /// Where each plotted friend's disc is: laid out by `DiscArrangement`, the same rule as the map.
    private struct Layout {
        let friends: [FriendPlace]
        let isBeyond: [Bool]
        let placed: [DiscArrangement.Placed]

        func placement(of id: FriendID) -> DiscArrangement.Placed? {
            guard let index = friends.firstIndex(where: { $0.id == id }) else { return nil }
            return placed.first { $0.members.contains(index) }
        }
    }

    private func layout(radius: CGFloat, center: CGPoint) -> Layout {
        let friends = plotted
        let raw = friends.map {
            RadarGeometry.point(distance: $0.distance ?? 0, bearing: $0.bearing ?? 0, scale: scale, radius: radius, center: center)
        }
        return Layout(
            friends: friends, isBeyond: raw.map(\.isBeyond),
            placed: DiscArrangement.arrange(points: raw.map(\.point), me: center, discRadius: FriendMarker.discSize / 2)
        )
    }

    private func friends(_ layout: Layout, radius: CGFloat, center: CGPoint) -> some View {
        ForEach(layout.placed, id: \.members) { placement in
            friend(placement, layout: layout, radius: radius, center: center)
        }
    }

    private func friend(_ placement: DiscArrangement.Placed, layout: Layout, radius: CGFloat, center: CGPoint) -> some View {
        let clearance = NearMe.Clearance(point: placement.center, isDisplaced: placement.isDisplaced, direction: placement.direction)
        let members = placement.members.map { layout.friends[$0] }
        return ZStack {
            if placement.isBubble {
                let lone = members.count == 1 ? members[0] : nil
                if placement.isDisplaced {
                    NearMeLeader(
                        from: placement.trueCenter, clearance: clearance,
                        color: lone?.currentColor(at: Date()) ?? .secondary, discRadius: DiscArrangement.bubbleSize / 2
                    )
                }
                Button {
                    onSelect(.friend(members[0].id))
                } label: {
                    FriendCountBubble(
                        text: lone?.initials ?? "\(members.count)", tint: lone?.color,
                        isSelected: members.contains { selection == .friend($0.id) }
                    )
                }
                .buttonStyle(.plain)
                .position(placement.center)
            } else {
                let place = members[0]
                let isBeyond = layout.isBeyond[placement.members[0]]
                if isBeyond {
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
                if placement.isDisplaced {
                    NearMeLeader(
                        from: placement.trueCenter, clearance: clearance,
                        color: place.currentColor(at: Date()), discRadius: FriendMarker.discSize / 2
                    )
                }
                Button {
                    onSelect(.friend(place.id))
                } label: {
                    FriendMarker(place: place, isSelected: selection == .friend(place.id), heading: heading)
                }
                .buttonStyle(.plain)
                .accessibilityHint(isBeyond ? Strings.radarBeyond : "")
                .position(placement.center)
            }
        }
    }

    private func placePin(_ placeSpot: PlaceSpot, radius: CGFloat, center: CGPoint) -> some View {
        let spot = spot(
            distance: placeSpot.distance ?? 0, bearing: placeSpot.bearing ?? 0, radius: radius, center: center,
            discRadius: PlacePin.footprint / 2
        )
        return Button {
            onSelect(.place(placeSpot.id))
        } label: {
            PlacePin(spot: placeSpot, isSelected: selection == .place(placeSpot.id), heading: heading)
        }
        .buttonStyle(.plain)
        .accessibilityHint(spot.isBeyond ? Strings.radarBeyond : "")
        .position(spot.point)
    }

    /// Every friend's name, and the selected place's, above all markers and off my dot. The
    /// selected one last, so it is on top of the others. A friend inside a count bubble has no
    /// name: the bubble stands for them.
    private func labels(radius: CGFloat, center: CGPoint) -> some View {
        let layout = layout(radius: radius, center: center)
        let ordered = plotted.sorted { (selection == .friend($0.id) ? 1 : 0) < (selection == .friend($1.id) ? 1 : 0) }
        let markers = layout.placed.map { placement in
            square(placement.center, placement.isBubble ? FriendCountBubble.footprint : FriendMarker.footprint)
        } + visibleSpots.map { placeSpot in
            square(spot(distance: placeSpot.distance ?? 0, bearing: placeSpot.bearing ?? 0, radius: radius, center: center, discRadius: PlacePin.footprint / 2).point, PlacePin.footprint)
        }
        return NameLabelLayout(me: center, markers: markers) {
            ForEach(ordered) { place in
                if let placement = layout.placement(of: place.id), !placement.isBubble {
                    FriendNameLabel(place: place, isSelected: selection == .friend(place.id))
                        .labelAnchor(placement.center, gap: FriendMarker.labelOffset, isPriority: selection == .friend(place.id))
                }
            }
            if case let .place(id) = selection, let placeSpot = visibleSpots.first(where: { $0.id == id }) {
                let point = spot(distance: placeSpot.distance ?? 0, bearing: placeSpot.bearing ?? 0, radius: radius, center: center, discRadius: PlacePin.footprint / 2).point
                PlaceNameLabel(spot: placeSpot)
                    .labelAnchor(point, gap: PlacePin.labelOffset, isPriority: true)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func square(_ center: CGPoint, _ side: CGFloat) -> CGRect {
        CGRect(x: center.x - side / 2, y: center.y - side / 2, width: side, height: side)
    }

    @ViewBuilder
    private func selectedLine(radius: CGFloat, center: CGPoint) -> some View {
        if let target = selectedTarget {
            let end = selectedEnd(target, radius: radius, center: center)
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

    /// Where the line to the selection ends: at a friend's disc or bubble where it is drawn.
    private func selectedEnd(
        _ target: (distance: Double, bearing: Double, color: Color, discRadius: CGFloat), radius: CGFloat, center: CGPoint
    ) -> CGPoint {
        if case let .friend(id) = selection, let placement = layout(radius: radius, center: center).placement(of: id) {
            return placement.center
        }
        return spot(distance: target.distance, bearing: target.bearing, radius: radius, center: center, discRadius: target.discRadius).point
    }

    private var selectedTarget: (distance: Double, bearing: Double, color: Color, discRadius: CGFloat)? {
        switch selection {
        case let .friend(id):
            guard let place = plotted.first(where: { $0.id == id }), let distance = place.distance else { return nil }
            return (distance, place.bearing ?? 0, place.currentColor(at: Date()), FriendMarker.footprint / 2)
        case let .place(id):
            guard let spot = spots.first(where: { $0.id == id }), let distance = spot.distance else { return nil }
            return (distance, spot.bearing ?? 0, spot.color, PlacePin.footprint / 2)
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
                if next != scaleIndex {
                    pinnedScaleIndex = next
                    pinnedForSelection = false
                }
            }
            .onEnded { _ in pinchStart = nil }
    }

    /// Something selected beyond the outer ring: zoom out just enough to show it. A scale pinned
    /// only for that goes back to following the friends when the selection no longer needs it.
    private func keepInView(_ selected: MapSelection?) {
        let distance: Double?
        switch selected {
        case let .friend(id): distance = places.first { $0.id == id }?.distance
        case let .place(id): distance = spots.first { $0.id == id }?.distance
        case nil: distance = nil
        }
        if pinnedForSelection {
            // Start again from the friends' own scale.
            pinnedScaleIndex = nil
            pinnedForSelection = false
        }
        guard let distance else { return }
        let needed = RadarGeometry.scaleIndex(fitting: distance)
        guard needed > scaleIndex else { return }
        if pinnedScaleIndex == nil { pinnedForSelection = true }
        pinnedScaleIndex = needed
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
