import FriendFinderKit
import SwiftUI

/// The panel at the bottom of the map, in the style of Find My: "Persoane", and "Locuri" when the
/// organizer's places are on offer. Collapsed: the title, a count and the first two rows.
/// Expanded: every row. A plain view, not a system sheet, so the other sheets and the banners
/// keep working above it.
struct BottomPanel: View {
    @Bindable var model: AppModel
    let places: [FriendPlace]
    let spots: [PlaceSpot]
    /// Height of the list when expanded.
    let expandedHeight: CGFloat

    /// Rows shown while collapsed at normal text sizes.
    static let collapsedRows = 2

    /// The filter and sort of the "Locuri" list, which outlive this view.
    private let listOptions = PlaceListOptions.shared
    @Environment(\.dynamicTypeSize) private var typeSize

    /// At accessibility sizes one row is enough: the map keeps at least half of the screen.
    private var collapsedCount: Int { typeSize.isAccessibilitySize ? 1 : Self.collapsedRows }

    private var segment: PanelSegment { model.placesAvailable ? model.panelSegment : .people }
    /// The places as the list shows them: filtered and sorted.
    private var shownSpots: [PlaceSpot] {
        PlaceListOptions.apply(spots, category: listOptions.category, order: listOptions.order)
    }
    private var rowCount: Int { segment == .people ? places.count : shownSpots.count }
    /// Any list can be pulled open: with one or two rows it shows the same rows with room to
    /// spare, which is better than a grip that does not answer.
    private var canExpand: Bool { rowCount > 0 }

    var body: some View {
        VStack(spacing: 0) {
            // The whole top of the panel answers a pull, not only the thin grip.
            VStack(spacing: 0) {
                handle
                header
                    .padding(.horizontal)
                    .padding(.bottom, 8)
            }
            .contentShape(Rectangle())
            .simultaneousGesture(pull)
            if segment == .people { MeetingPointPanelRow(model: model) }
            switch segment {
            case .people: people
            case .places:
                if !spots.isEmpty {
                    PlaceFilterBar(spots: spots, options: listOptions)
                        .padding(.horizontal)
                        .padding(.bottom, 8)
                }
                placeList
            }
        }
        .background {
            UnevenRoundedRectangle(topLeadingRadius: 22, topTrailingRadius: 22)
                .fill(.regularMaterial)
                .shadow(color: .black.opacity(0.15), radius: 8, y: -2)
                .ignoresSafeArea(edges: .bottom)
        }
        // Collapsed, the panel stays at a size that leaves the map room; the expanded list
        // scrolls, so it may use the full text size.
        .dynamicTypeSize(...(model.panelExpanded ? DynamicTypeSize.accessibility5 : DynamicTypeSize.xxxLarge))
        .animation(.snappy(duration: 0.25), value: model.panelExpanded)
        .animation(.snappy(duration: 0.25), value: segment)
    }

    // MARK: Header

    /// The grip: tap or drag it to open and close the list.
    private var handle: some View {
        Capsule()
            .fill(.secondary.opacity(0.6))
            .frame(width: 40, height: 5)
            .frame(maxWidth: .infinity, minHeight: 30)
            .contentShape(Rectangle())
            .onTapGesture { toggle() }
            .accessibilityElement()
            .accessibilityLabel(model.panelExpanded ? Strings.panelCollapse : Strings.panelExpand)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { toggle() }
            .accessibilityHidden(!canExpand)
    }

    /// Pull up to open, down to close; judged by where the finger is heading when it lifts.
    private var pull: some Gesture {
        DragGesture(minimumDistance: 6).onEnded { value in
            let travel = value.translation.height, heading = value.predictedEndTranslation.height
            if (travel < -14 || heading < -60), canExpand { model.panelExpanded = true }
            if travel > 14 || heading > 60 { model.panelExpanded = false }
        }
    }

    private func toggle() {
        guard canExpand || model.panelExpanded else { return }
        model.panelExpanded.toggle()
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                if model.placesAvailable {
                    Picker(Strings.panelSegmentLabel, selection: $model.panelSegment) {
                        Text(Strings.peopleTitle).tag(PanelSegment.people)
                        Text(Strings.placesTitle).tag(PanelSegment.places)
                    }
                    .pickerStyle(.segmented)
                    .fixedSize()
                    .accessibilityLabel(Strings.panelSegmentLabel)
                } else {
                    Text(Strings.peopleTitle)
                        .ffHeading(19, relativeTo: .title3)
                        .accessibilityAddTraits(.isHeader)
                }
                Spacer(minLength: 0)
                if let count = countText {
                    Text(count)
                        .ffLabel(large: true)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            if segment == .people, model.status.nearbyPhoneCount > 0 {
                Text(Strings.nearbyPhones(model.status.nearbyPhoneCount))
                    .ffLabel()
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var countText: String? {
        switch segment {
        case .people: places.isEmpty ? nil : Strings.friendCount(places.count)
        case .places: spots.isEmpty ? nil : Strings.placeCount(shownSpots.count)
        }
    }

    // MARK: People

    @ViewBuilder
    private var people: some View {
        if places.isEmpty {
            FriendsEmptyState(model: model)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal)
                .padding(.bottom, 12)
        } else if model.panelExpanded {
            List {
                ForEach(places) { place in
                    Button { select(.friend(place.id)) } label: { FriendRow(place: place) }
                        .foregroundStyle(.primary)
                        .listRowBackground(Color.clear)
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            PingSwipeAction(model: model, friend: place.id)
                        }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            // The last row can be scrolled up out from under the floating tab bar.
            .contentMargins(.bottom, 84, for: .scrollContent)
            .frame(height: expandedHeight)
        } else {
            collapsed(places.prefix(collapsedCount).map { place in
                AnyRow(id: AnyHashable(place.id)) {
                    Button { select(.friend(place.id)) } label: { FriendRow(place: place) }
                }
            })
        }
    }

    // MARK: Places

    @ViewBuilder
    private var placeList: some View {
        if spots.isEmpty {
            Text(Strings.placesEmpty)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal)
                .padding(.bottom, 12)
        } else if model.panelExpanded {
            List {
                ForEach(shownSpots) { spot in
                    Button { select(.place(spot.id)) } label: { PlaceRow(spot: spot) }
                        .foregroundStyle(.primary)
                        .listRowBackground(Color.clear)
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .contentMargins(.bottom, 84, for: .scrollContent)
            // The filter bar takes room above the list.
            .frame(height: max(120, expandedHeight - 90))
        } else {
            collapsed(shownSpots.prefix(collapsedCount).map { spot in
                AnyRow(id: AnyHashable(spot.id)) {
                    Button { select(.place(spot.id)) } label: { PlaceRow(spot: spot) }
                }
            })
        }
    }

    // MARK: Rows

    /// The first rows, with a "see all" line when there are more.
    private func collapsed(_ rows: [AnyRow]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                if index > 0 { Divider().padding(.leading, 68) }
                row.content
                    .buttonStyle(.plain)
                    .padding(.horizontal)
                    .padding(.vertical, 8)
            }
            if canExpand {
                Button(Strings.panelExpand) { model.panelExpanded = true }
                    .ffHeading(13, relativeTo: .subheadline)
                    .padding(.horizontal)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.bottom, 6)
    }

    /// Selecting from the list closes it, so the card and the map are in view.
    private func select(_ selection: MapSelection) {
        model.select(selection)
        model.panelExpanded = false
    }
}

/// A row of either list, for the collapsed panel.
private struct AnyRow: Identifiable {
    let id: AnyHashable
    let content: AnyView

    init(id: AnyHashable, @ViewBuilder content: () -> some View) {
        self.id = id
        self.content = AnyView(content())
    }
}

private struct PanelPreview: View {
    @State private var model: AppModel

    init(expanded: Bool, segment: PanelSegment = .people, hasFriends: Bool = true) {
        let model = AppModel(finder: DemoFriendFinder(name: "Mihai", inGroup: true, hasFriends: hasFriends, scene: .downtown) {
            $0.nearbyPhoneCount = 14
        })
        model.panelExpanded = expanded
        model.panelSegment = segment
        _model = State(initialValue: model)
    }

    var body: some View {
        VStack {
            Spacer()
            BottomPanel(
                model: model,
                places: FriendPlaces.make(friends: model.friends, me: model.me),
                spots: PlaceSpot.make(model.venue, me: model.me),
                expandedHeight: 320
            )
        }
        .background(BrandTheme.active.highlight.opacity(0.3))
    }
}

#Preview("Panou strâns") {
    PanelPreview(expanded: false)
}

#Preview("Panou deschis") {
    PanelPreview(expanded: true)
}

#Preview("Locuri") {
    PanelPreview(expanded: false, segment: .places)
}

#Preview("Panou, nimeni încă") {
    PanelPreview(expanded: false, hasFriends: false)
}
