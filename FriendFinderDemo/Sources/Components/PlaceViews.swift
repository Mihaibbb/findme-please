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
        bearing.map { Strings.direction(bearing: $0, heading: heading) }
    }

    /// Nearer than my GPS can tell a direction for, but not inside the place's own area. A place
    /// does not move, so only my accuracy counts.
    func isClose(myAccuracy: Double?, wasClose: Bool) -> Bool {
        guard let distance, !isHere else { return false }
        return CloseBy.isClose(distance: distance, myAccuracy: myAccuracy, friendAccuracy: nil, freshness: .live, wasClose: wasClose)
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
    /// What the pin covers on screen, selected tint included, for the label layout.
    static let footprint: CGFloat = 36
    /// From the pin's centre to the nearest edge of its name label.
    static let labelOffset: CGFloat = size * 0.6 + 4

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
                    .ffHeading(16, relativeTo: .headline, uppercase: false)
                    .lineLimit(2)
                HStack(spacing: 6) {
                    Text(Strings.crowdLevel(spot.place.level))
                        .fontWeight(spot.place.level >= .busy ? .semibold : .regular)
                    if let distance = spot.distanceText {
                        Text("·")
                        Text(distance)
                    }
                }
                .ffLabel(large: true)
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
/// and the way to the compass. At accessibility text sizes it keeps to one line of text, so the
/// map stays usable above it.
struct SelectedPlaceCard: View {
    let spot: PlaceSpot
    /// Anonymous phones in the whole venue, for "N din cele M de telefoane".
    let total: Int
    let heading: HeadingState
    /// My GPS accuracy, for the close-range rule.
    let myAccuracy: Double?
    let onOpenCompass: () -> Void
    let onClose: () -> Void

    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var wasClose = false

    private var compact: Bool { typeSize.isAccessibilitySize }
    private var isClose: Bool { spot.isClose(myAccuracy: myAccuracy, wasClose: wasClose) }

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 10 : 12) {
            HStack(alignment: compact ? .center : .top, spacing: 12) {
                PlaceSymbol(spot: spot, size: compact ? 32 : 40)
                VStack(alignment: .leading, spacing: 3) {
                    Text(spot.place.name)
                        .ffHeading(compact ? 17 : 20, relativeTo: compact ? .headline : .title3, uppercase: false)
                        .lineLimit(compact ? 1 : 2)
                        .accessibilityAddTraits(.isHeader)
                    if compact {
                        Text(compactLine)
                            .ffLabel(large: true)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    } else {
                        Text(levelLine)
                            .ffLabel(large: true)
                            .fixedSize(horizontal: false, vertical: true)
                        if let distance = spot.distanceText {
                            Text(spot.walkingText.map { "\(distance) · \($0)" } ?? distance)
                                .ffNumeric(15, relativeTo: .subheadline)
                        }
                        if let countLine {
                            Text(countLine)
                                .ffLabel()
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        NoHeadingNote(heading: heading)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
                closeButton
            }
            // The arrow and the button side by side, as long as they fit, so the text above keeps
            // the card's whole width.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    PlacePointer(spot: spot, heading: heading, isClose: isClose, compact: true)
                    Spacer(minLength: 0)
                    compassButton
                }
                VStack(alignment: .leading, spacing: 10) {
                    PlacePointer(spot: spot, heading: heading, isClose: isClose, compact: true)
                    compassButton
                }
            }
            QueueRow(place: spot.place, orderPlaceID: orderPlaceID, onShowRoute: onOpenCompass)
            if spot.place.category == .restaurant, !queueButtonShown { PickupEntry(placeID: spot.place.id) }
        }
        .padding(compact ? 12 : 16)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
        .shadow(color: .black.opacity(0.18), radius: 10, y: 3)
        .accessibilityElement(children: .contain)
        .onChange(of: isClose) { _, close in wasClose = close }
    }

    /// "Scenă · foarte aglomerat".
    private var levelLine: String {
        "\(Strings.placeCategory(spot.place.category)) · \(Strings.crowdLevel(spot.place.level))"
    }

    /// The compact card's one line: "foarte aglomerat · 220 m".
    private var compactLine: String {
        [Strings.crowdLevel(spot.place.level), spot.distanceText].compactMap { $0 }.joined(separator: " · ")
    }

    /// "22 din cele 80 de telefoane din festival", on its own line. Only from 2 on: a single phone
    /// says nothing and would point at one person.
    private var countLine: String? {
        spot.place.count >= 2 ? Strings.placePhones(count: spot.place.count, total: total) : nil
    }

    /// The pink "join the queue" button is in this card: the compass button steps back.
    private var queueButtonShown: Bool {
        QueueModel.hasQueue(spot.place.category) && QueueCenter.shared.ticket == nil
    }

    private var orderPlaceID: String? { spot.place.category == .restaurant ? spot.place.id : nil }

    private var compassButton: some View {
        Button(action: onOpenCompass) {
            Label(Strings.openCompass, systemImage: "location.north.line.fill")
                .lineLimit(1)
                .fixedSize()
        }
        .buttonStyle(queueButtonShown ? .ffOutlined : .ffProminent)
        .controlSize(compact ? .regular : .large)
        .disabled(spot.distance == nil)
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
/// the place's area, and the distance alone under the GPS limit, where an arrow would be noise.
private struct PlacePointer: View {
    let spot: PlaceSpot
    let heading: HeadingState
    let isClose: Bool
    let compact: Bool

    var body: some View {
        if spot.isHere {
            Text(Strings.placeHere)
                .ffLabel(large: true)
                .frame(width: compact ? nil : 84)
        } else if isClose, let distance = spot.distance {
            let text = CloseBy.distanceText(meters: distance)
            let layout = compact ? AnyLayout(HStackLayout(spacing: 8)) : AnyLayout(VStackLayout(spacing: 2))
            layout {
                Image(systemName: "dot.radiowaves.left.and.right")
                    .font(compact ? .title3 : .title2)
                    .foregroundStyle(.tint)
                Text(text)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .frame(width: compact ? nil : 84)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(Strings.closeByTitle(name: spot.place.name)) \(text)")
        } else if let bearing = spot.bearing {
            SmallDirectionArrow(heading: heading, bearing: bearing, targetName: spot.place.name, compact: compact)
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
                SelectedPlaceCard(spot: first, total: model.venue.total, heading: model.heading, myAccuracy: model.me.accuracyMeters, onOpenCompass: {}, onClose: {})
            }
        }
        .padding()
        .background(BrandTheme.active.highlight.opacity(0.2))
    }
}

#Preview("Locuri") {
    PlacePreview()
}
