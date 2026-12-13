import FriendFinderKit
import SwiftUI

/// "Prieteni": the group as a list, nearest first, each with distance and freshness. A tap shows
/// the friend on the map; a swipe sends "Vino la mine". "Adaugă pe cineva" stays above the tab
/// bar, where the thumb is, and leaving the group is the last row, behind a question.
///
/// Built so a scroll position survives the updates that arrive every second: the rows have the
/// friend's id as identity, the list's structure does not change with the status, and nothing
/// here is rebuilt by a `Menu`.
struct FriendsTab: View {
    @Bindable var model: AppModel
    @State private var confirmLeave = false

    private var places: [FriendPlace] { FriendPlaces.make(friends: model.friends, me: model.me) }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if places.isEmpty {
                        FriendsEmptyState(model: model)
                            .padding(.vertical, 6)
                    }
                    ForEach(places) { place in
                        HStack(spacing: 4) {
                            Button {
                                // The compass that was open belongs to the old selection.
                                model.path = []
                                model.select(.friend(place.id))
                            } label: { FriendRow(place: place) }
                                .buttonStyle(.plain)
                                .foregroundStyle(.primary)
                                .accessibilityHint(Strings.showOnMap)
                            PingRowButton(model: model, friend: place.id)
                        }
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                PingSwipeAction(model: model, friend: place.id)
                            }
                    }
                } header: {
                    header
                }
                Section {
                    MeetingPointRow(model: model)
                }
                Section {
                    Button(role: .destructive) { confirmLeave = true } label: {
                        Label(Strings.leaveGroup, systemImage: "rectangle.portrait.and.arrow.right")
                            .frame(minHeight: 44, alignment: .leading)
                    }
                    .accessibilityHint(Strings.leaveGroupRowHint)
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle(Strings.tabFriends.uppercased())
            // The large title shares the bar row: no empty row under the festival strip.
            .toolbarTitleDisplayMode(.inlineLarge)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                addPersonButton
            }
            .confirmationDialog(Strings.leaveGroupConfirmTitle, isPresented: $confirmLeave, titleVisibility: .visible) {
                Button(Strings.leaveGroup, role: .destructive) { model.leaveGroup() }
                Button(Strings.cancel, role: .cancel) {}
            } message: {
                Text(Strings.leaveGroupConfirmMessage)
            }
        }
    }

    /// The count, and how many phones with the app are around.
    @ViewBuilder
    private var header: some View {
        if !places.isEmpty || model.status.nearbyPhoneCount > 0 {
            VStack(alignment: .leading, spacing: 2) {
                if !places.isEmpty { Text(Strings.friendCount(places.count)) }
                if model.status.nearbyPhoneCount > 0 {
                    Text(Strings.nearbyPhones(model.status.nearbyPhoneCount))
                        .ffLabel()
                        .textCase(nil)
                }
            }
        }
    }

    /// The two ways in, above the tab bar: the code, and bringing two phones together.
    private var addPersonButton: some View {
        GlassContainer(spacing: 10) {
            VStack(spacing: 10) {
                Button {
                    model.shownQR = .myCode
                } label: {
                    Label(Strings.addPerson, systemImage: "person.badge.plus")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.ffProminent)
                .accessibilityHint(Strings.addPersonHint)
                if model.status.pairingAvailable {
                    Button {
                        model.openNearbyPairing(.inviter)
                    } label: {
                        Label(Strings.nearbyAdd, systemImage: "iphone.gen3.radiowaves.left.and.right")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.ffGlass)
                    .accessibilityHint(Strings.nearbyAddHint)
                }
            }
        }
        .controlSize(.large)
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
    }
}

#Preview("Prieteni") {
    FriendsTab(model: AppModel(finder: DemoFriendFinder(name: "Mihai", inGroup: true, scene: .downtown) {
        $0.nearbyPhoneCount = 14
    }))
}

#Preview("Nimeni încă") {
    FriendsTab(model: AppModel(finder: DemoFriendFinder(name: "Mihai", inGroup: true, hasFriends: false)))
}
