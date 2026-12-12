import FriendFinderKit
import SwiftUI

/// The friends at the bottom of the map. Collapsed: one row of chips, nearest first. Expanded: the
/// whole list, with the swipe actions of its rows. A plain view, not a system sheet, so the other
/// sheets and the ping banner keep working above it.
struct FriendsPanel: View {
    @Bindable var model: AppModel
    let places: [FriendPlace]
    /// Height of the list when expanded.
    let expandedHeight: CGFloat

    var body: some View {
        VStack(spacing: 0) {
            handle
            if model.friends.isEmpty {
                FriendsEmptyState(model: model)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal)
                    .padding(.bottom, 12)
            } else if model.friendsPanelExpanded {
                list
            } else {
                chips
            }
        }
        .background {
            UnevenRoundedRectangle(topLeadingRadius: 22, topTrailingRadius: 22)
                .fill(.regularMaterial)
                .shadow(color: .black.opacity(0.15), radius: 8, y: -2)
                .ignoresSafeArea(edges: .bottom)
        }
        .animation(.snappy(duration: 0.25), value: model.friendsPanelExpanded)
    }

    /// The grip: tap or drag it to open and close the list.
    private var handle: some View {
        Capsule()
            .fill(.secondary.opacity(0.6))
            .frame(width: 40, height: 5)
            .frame(maxWidth: .infinity, minHeight: 24)
            .contentShape(Rectangle())
            .onTapGesture { model.friendsPanelExpanded.toggle() }
            .gesture(
                DragGesture(minimumDistance: 8).onEnded { value in
                    if value.translation.height < -24 { model.friendsPanelExpanded = true }
                    if value.translation.height > 24 { model.friendsPanelExpanded = false }
                }
            )
            .disabled(model.friends.isEmpty)
            .accessibilityElement()
            .accessibilityLabel(model.friendsPanelExpanded ? Strings.panelCollapse : Strings.panelExpand)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { model.friendsPanelExpanded.toggle() }
            .accessibilityHidden(model.friends.isEmpty)
    }

    private var chips: some View {
        ScrollViewReader { reader in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(places) { place in
                        Button {
                            select(place.id)
                        } label: {
                            FriendChip(place: place, isSelected: model.selectedFriend == place.id, heading: model.me.headingDegrees)
                        }
                        .buttonStyle(.plain)
                        .id(place.id)
                    }
                }
                .padding(.horizontal)
                .padding(.bottom, 10)
            }
            .onChange(of: model.selectedFriend) { _, id in
                guard let id else { return }
                withAnimation { reader.scrollTo(id, anchor: .center) }
            }
        }
    }

    private var list: some View {
        List {
            ForEach(places) { place in
                Button {
                    select(place.id)
                } label: {
                    FriendRow(friend: place.friend, me: model.me)
                }
                .foregroundStyle(.primary)
                .listRowBackground(model.selectedFriend == place.id ? place.color.opacity(0.18) : Color.clear)
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    PingSwipeAction(model: model, friend: place.id)
                }
                .accessibilityAddTraits(model.selectedFriend == place.id ? .isSelected : [])
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .frame(height: expandedHeight)
    }

    /// Selecting from the list closes it, so the friend's card and the map are in view.
    private func select(_ id: FriendID) {
        model.selectedFriend = id
        model.friendsPanelExpanded = false
    }
}

/// A friend in the collapsed panel: freshness dot, name, and the distance or why there is none.
struct FriendChip: View {
    let place: FriendPlace
    let isSelected: Bool
    let heading: Double?

    var body: some View {
        FreshnessTimeline(updatedAt: place.friend.updatedAt) { now in
            HStack(spacing: 8) {
                FreshnessDot(freshness: place.friend.isPaused ? nil : place.friend.freshness(at: now), size: 10)
                VStack(alignment: .leading, spacing: 0) {
                    Text(place.name)
                        .font(.subheadline.weight(.semibold))
                    if let detail {
                        Text(detail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .lineLimit(1)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(isSelected ? place.color.opacity(0.22) : Color(.tertiarySystemFill), in: Capsule())
            .overlay {
                Capsule().strokeBorder(isSelected ? place.color : .clear, lineWidth: 2)
            }
            .contentShape(Capsule())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(place.accessibilityLabel(heading: heading, now: now))
            .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        }
    }

    private var detail: String? {
        if place.friend.isPaused { return Strings.paused }
        if place.friend.coordinate == nil { return Strings.noPosition }
        return place.distanceText
    }
}

private struct PanelPreview: View {
    @State private var model: AppModel

    init(expanded: Bool, hasFriends: Bool = true) {
        let model = AppModel(finder: DemoFriendFinder(name: "Mihai", inGroup: true, hasFriends: hasFriends, scene: .downtown))
        model.friendsPanelExpanded = expanded
        _model = State(initialValue: model)
    }

    var body: some View {
        VStack {
            Spacer()
            FriendsPanel(model: model, places: FriendPlaces.make(friends: model.friends, me: model.me), expandedHeight: 320)
        }
        .background(Color.teal.opacity(0.3))
    }
}

#Preview("Panou strâns") {
    PanelPreview(expanded: false)
}

#Preview("Panou deschis") {
    PanelPreview(expanded: true)
}

#Preview("Panou, nimeni încă") {
    PanelPreview(expanded: false, hasFriends: false)
}
