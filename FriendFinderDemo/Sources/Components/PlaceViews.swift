import FriendFinderKit
import SwiftUI

/// One of the organizer's places as the map, the radar and the panel see it: where it is
/// relative to me, if my position is known.
struct PlaceSpot: Identifiable, Equatable {
    let place: Place
    /// Metres from me; `nil` while my position is unknown.
    let distance: Double?
    /// Degrees clockwise from north, from me to the place.
    let bearing: Double?

    var id: String { place.id }
    var distanceText: String? { distance.map { Strings.distance(meters: $0) } }
    var symbol: String { PlaceSpot.symbol(place.category) }
    var color: Color { CrowdStyle.color(place.level) }

    /// Inside the place's own area.
    var isHere: Bool {
        guard let distance else { return false }
        return distance <= Double(place.radiusMeters)
    }

    /// Where the place is, in words: relative to the way the phone points, or to north.
    func directionText(heading: Double?) -> String? {
        guard let bearing else { return nil }
        if let heading {
            return Strings.direction(relativeAngle: Geo.relativeAngle(bearing: bearing, heading: heading))
        }
        return Strings.direction(bearing: bearing)
    }

    func accessibilityLabel(heading: Double?) -> String {
        Strings.placeLabel(
            name: place.name, category: place.category, level: place.level,
            distance: distanceText, direction: directionText(heading: heading)
        )
    }

    /// The SF Symbol of a category.
    static func symbol(_ category: PlaceCategory) -> String {
        switch category {
        case .restaurant: "fork.knife"
        case .bar: "wineglass.fill"
        case .stage: "music.mic"
        case .entrance: "door.left.hand.open"
        case .toilets: "toilet.fill"
        case .medical: "cross.case.fill"
        case .other: "mappin"
        }
    }

    /// Every place, in the snapshot's order (busiest first).
    static func make(_ snapshot: PlacesSnapshot, me: SelfState) -> [PlaceSpot] {
        snapshot.places.map { place in
            guard let mine = me.coordinate else { return PlaceSpot(place: place, distance: nil, bearing: nil) }
            let polar = RadarGeometry.polar(from: mine, to: place.coordinate)
            return PlaceSpot(place: place, distance: polar.distance, bearing: polar.bearing)
        }
    }
}

/// A small rounded square with the category symbol, tinted by how crowded the place is. Its
/// centre is the view's centre.
struct PlacePin: View {
    let spot: PlaceSpot
    let isSelected: Bool
    /// Read only by the VoiceOver label.
    let heading: HeadingState

    static let size: CGFloat = 28

    var body: some View {
        PlaceSymbol(spot: spot, size: Self.size)
            .background {
                if isSelected {
                    RoundedRectangle(cornerRadius: 12)
                        .fill(spot.color.opacity(0.3))
                        .padding(-7)
                }
            }
            .scaleEffect(isSelected ? 1.2 : 1)
            .shadow(color: .black.opacity(0.3), radius: 2, y: 1)
            .animation(.easeOut(duration: 0.2), value: isSelected)
            .modifier(PlaceAccessibility(spot: spot, heading: heading, isSelected: isSelected))
    }
}

/// The symbol on its level-coloured square. White on the dark tints, near-black on yellow.
struct PlaceSymbol: View {
    let spot: PlaceSpot
    var size: CGFloat = 28

    var body: some View {
        Image(systemName: spot.symbol)
            .font(.system(size: size * 0.5, weight: .semibold))
            .foregroundStyle(spot.place.level == .moderate ? Color.black.opacity(0.8) : .white)
            .frame(width: size, height: size)
            .background(spot.color, in: RoundedRectangle(cornerRadius: size * 0.28))
            .overlay {
                RoundedRectangle(cornerRadius: size * 0.28).strokeBorder(.white, lineWidth: 2)
            }
            .accessibilityHidden(true)
    }
}

/// The VoiceOver label of a place pin, reading the heading in its own body.
private struct PlaceAccessibility: ViewModifier {
    let spot: PlaceSpot
    let heading: HeadingState
    let isSelected: Bool

    func body(content: Content) -> some View {
        content
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(spot.accessibilityLabel(heading: heading.degrees))
            .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

/// The selected place's name under its pin, in the label layer.
struct PlaceNameLabel: View {
    let spot: PlaceSpot

    var body: some View {
        Text(spot.place.name)
            .font(.caption.weight(.semibold))
            .lineLimit(1)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(.regularMaterial, in: Capsule())
            .overlay { Capsule().strokeBorder(spot.color, lineWidth: 1.5) }
            .fixedSize()
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .accessibilityHidden(true)
            .allowsHitTesting(false)
    }
}

/// A place in the panel: symbol, name, level in words and distance from me.
struct PlaceRow: View {
    let spot: PlaceSpot

    var body: some View {
        HStack(spacing: 12) {
            PlaceSymbol(spot: spot, size: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(spot.place.name)
                    .font(.headline)
                    .lineLimit(2)
                HStack(spacing: 6) {
                    Text(Strings.crowdLevel(spot.place.level))
                        .fontWeight(spot.place.level >= .busy ? .semibold : .regular)
                    if let distance = spot.distanceText {
                        Text("·")
                        Text(distance)
                    }
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spot.accessibilityLabel(heading: nil))
    }
}

/// The card for the selected place: name, category, how crowded, distance, an arrow toward it,
/// and the way to the compass.
struct SelectedPlaceCard: View {
    let spot: PlaceSpot
    /// Anonymous phones in the whole venue, for "N telefoane din M".
    let total: Int
    let heading: HeadingState
    let onOpenCompass: () -> Void
    let onClose: () -> Void

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                PlaceSymbol(spot: spot, size: typeSize.isAccessibilitySize ? 32 : 40)
                VStack(alignment: .leading, spacing: 3) {
                    Text(spot.place.name)
                        .font(.title3.bold())
                        .lineLimit(typeSize.isAccessibilitySize ? 1 : 2)
                        .accessibilityAddTraits(.isHeader)
                    Text(levelLine)
                        .font(.subheadline.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                    if let countLine {
                        Text(countLine)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
                if !typeSize.isAccessibilitySize {
                    PlacePointer(spot: spot, heading: heading, compact: false)
                }
                closeButton
            }
            if typeSize.isAccessibilitySize {
                PlacePointer(spot: spot, heading: heading, compact: true)
            }
            Button(action: onOpenCompass) {
                Label(Strings.openCompass, systemImage: "location.north.line.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(spot.distance == nil)
        }
        .padding(16)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
        .shadow(color: .black.opacity(0.18), radius: 10, y: 3)
        .accessibilityElement(children: .contain)
    }

    /// "Scenă · foarte aglomerat".
    private var levelLine: String {
        "\(Strings.placeCategory(spot.place.category)) · \(Strings.crowdLevel(spot.place.level))"
    }

    /// "22 de telefoane din 80 · 220 m". The count only from 2 on: a single phone says nothing
    /// and would point at one person.
    private var countLine: String? {
        var parts: [String] = []
        if spot.place.count >= 2 { parts.append(Strings.placePhones(count: spot.place.count, total: total)) }
        if let distance = spot.distanceText { parts.append(distance) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private var closeButton: some View {
        Button(action: onClose) {
            Image(systemName: "xmark.circle.fill")
                .font(.title2)
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(.secondary)
                .frame(minWidth: 44, minHeight: 44, alignment: .topTrailing)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Strings.cardClose)
    }
}

/// The small arrow toward a place, relative to where the phone points; "Ești chiar aici." inside
/// the place's area. The only part of the card that redraws when the phone turns.
private struct PlacePointer: View {
    let spot: PlaceSpot
    let heading: HeadingState
    let compact: Bool

    var body: some View {
        if spot.isHere {
            Text(Strings.placeHere)
                .font(.subheadline.weight(.semibold))
                .frame(width: compact ? nil : 84)
        } else if let bearing = spot.bearing, let distance = spot.distanceText {
            let degrees = heading.degrees
            let direction = spot.directionText(heading: degrees) ?? ""
            let layout = compact ? AnyLayout(HStackLayout(spacing: 10)) : AnyLayout(VStackLayout(spacing: 2))
            layout {
                CompassArrow(
                    angleDegrees: Geo.relativeAngle(bearing: bearing, heading: degrees ?? 0),
                    showsNorthMarker: degrees == nil
                )
                .frame(width: compact ? 40 : 56, height: compact ? 40 : 56)
                Text(direction)
                    .font(compact ? .subheadline : .caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(compact ? .leading : .center)
                    .lineLimit(2)
            }
            .frame(width: compact ? nil : 84)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Strings.placeArrowLabel(direction: direction, distance: distance))
        }
    }
}

private struct PlacePreview: View {
    @State private var model = AppModel(finder: DemoFriendFinder(name: "Mihai", inGroup: true, scene: .downtown))

    var body: some View {
        let spots = PlaceSpot.make(model.venue, me: model.me)
        VStack(spacing: 16) {
            HStack(spacing: 14) {
                ForEach(spots) { spot in
                    PlacePin(spot: spot, isSelected: spot.id == spots.first?.id, heading: model.heading)
                }
            }
            ForEach(spots.prefix(3)) { PlaceRow(spot: $0) }
            if let first = spots.first {
                SelectedPlaceCard(spot: first, total: model.venue.total, heading: model.heading, onOpenCompass: {}, onClose: {})
            }
        }
        .padding()
        .background(Color.teal.opacity(0.2))
    }
}

#Preview("Locuri") {
    PlacePreview()
}
