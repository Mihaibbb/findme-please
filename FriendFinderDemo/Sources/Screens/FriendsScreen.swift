import FriendFinderKit
import SwiftUI

struct FriendsScreen: View {
    let model: AppModel
    @State private var confirmLeave = false

    var body: some View {
        NavigationStack {
            List {
                if model.friends.isEmpty {
                    emptyState
                }
                ForEach(model.friends) { friend in
                    NavigationLink(value: friend.id) {
                        FriendRow(friend: friend, me: model.me)
                    }
                }
            }
            .connectionBanner(model)
            .navigationTitle(Strings.friendsTitle)
            .navigationDestination(for: FriendID.self) { id in
                CompassScreen(model: model, friendID: id)
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(Strings.leaveGroup, role: .destructive) { confirmLeave = true }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    DiagnosticsButton(model: model)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        model.showGroupCode()
                    } label: {
                        Image(systemName: "qrcode")
                    }
                    .accessibilityLabel(Strings.showGroupCode)
                }
            }
            .confirmationDialog(Strings.leaveGroupConfirmTitle, isPresented: $confirmLeave, titleVisibility: .visible) {
                Button(Strings.leaveGroup, role: .destructive) { model.leaveGroup() }
                Button(Strings.cancel, role: .cancel) {}
            } message: {
                Text(Strings.leaveGroupConfirmMessage)
            }
        }
    }
}

extension FriendsScreen {
    /// An empty list means "nobody joined" only when nothing blocks the search.
    @ViewBuilder
    fileprivate var emptyState: some View {
        if model.blocker != nil {
            Text(Strings.friendsEmptyBlocked).foregroundStyle(.secondary)
        } else {
            VStack(alignment: .leading, spacing: 12) {
                Text(Strings.friendsEmpty).foregroundStyle(.secondary)
                Button(Strings.showGroupCode) { model.showGroupCode() }
                    .buttonStyle(.borderedProminent)
            }
        }
    }
}

private struct FriendRow: View {
    let friend: FriendState
    let me: SelfState

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { timeline in
            HStack(spacing: 12) {
                FreshnessDot(freshness: friend.freshness(at: timeline.date))
                VStack(alignment: .leading, spacing: 2) {
                    Text(friend.name.isEmpty ? Strings.unnamedFriend : friend.name).font(.headline)
                    Text(detail(now: timeline.date)).font(.subheadline).foregroundStyle(.secondary)
                }
            }
            .accessibilityElement(children: .combine)
        }
    }

    private func detail(now: Date) -> String {
        guard let coordinate = friend.coordinate, let updatedAt = friend.updatedAt else {
            return friend.isPaused ? Strings.paused : Strings.noPosition
        }
        let age = Strings.age(seconds: now.timeIntervalSince(updatedAt))
        guard let mine = me.coordinate else { return age }
        let distance = Strings.distance(meters: Geo.distanceMeters(from: mine, to: coordinate))
        return Strings.distanceAndAge(distance: distance, age: age)
    }
}

struct FreshnessDot: View {
    let freshness: Freshness?

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: 14, height: 14)
            .accessibilityLabel(label)
    }

    private var color: Color {
        switch freshness {
        case .live: .green
        case .recent: .orange
        case .old: .red
        case nil: .gray
        }
    }

    private var label: String {
        switch freshness {
        case .live: Strings.freshLive
        case .recent: Strings.freshRecent
        case .old: Strings.freshOld
        case nil: Strings.freshUnknown
        }
    }
}

#Preview {
    FriendsScreen(model: AppModel(finder: DemoFriendFinder(name: "Mihai", inGroup: true)))
}

#Preview("Listă goală") {
    FriendsScreen(model: AppModel(finder: DemoFriendFinder(name: "Mihai", inGroup: true, hasFriends: false)))
}

#Preview("Listă goală, Bluetooth oprit") {
    FriendsScreen(model: AppModel(
        finder: DemoFriendFinder(name: "Mihai", inGroup: true, hasFriends: false) { $0.bluetooth = .poweredOff }
    ))
}
