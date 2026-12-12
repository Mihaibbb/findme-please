import FriendFinderKit
import SwiftUI

/// One friend in the expanded panel: freshness dot, name, and distance with age or the reason
/// there is no position.
struct FriendRow: View {
    let friend: FriendState
    let me: SelfState

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { timeline in
            HStack(spacing: 12) {
                FreshnessDot(freshness: friend.isPaused ? nil : friend.freshness(at: timeline.date))
                VStack(alignment: .leading, spacing: 2) {
                    Text(friend.name.isEmpty ? Strings.unnamedFriend : friend.name).font(.headline)
                    Text(detail(now: timeline.date)).font(.subheadline).foregroundStyle(.secondary)
                }
            }
            .accessibilityElement(children: .combine)
        }
    }

    private func detail(now: Date) -> String {
        // A paused friend has no position worth showing, however old the last one is.
        if friend.isPaused { return Strings.paused }
        guard let coordinate = friend.coordinate, let updatedAt = friend.updatedAt else {
            return Strings.noPosition
        }
        let age = Strings.age(seconds: now.timeIntervalSince(updatedAt))
        guard let mine = me.coordinate else { return age }
        let distance = Strings.distance(meters: Geo.distanceMeters(from: mine, to: coordinate))
        return Strings.distanceAndAge(distance: distance, age: age)
    }
}

/// The row's "Vino la mine" swipe action, with the shared cooldown.
struct PingSwipeAction: View {
    let model: AppModel
    let friend: FriendID

    var body: some View {
        let sent = model.pings.isCoolingDown(friend, at: Date())
        Button {
            model.pings.send(to: friend)
        } label: {
            Label(sent ? Strings.pingSent : Strings.pingButton, systemImage: sent ? "checkmark" : "hand.wave.fill")
        }
        .tint(.blue)
        .disabled(sent)
    }
}

struct FreshnessDot: View {
    let freshness: Freshness?
    var size: CGFloat = 14

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: size, height: size)
            .accessibilityLabel(Self.label(for: freshness))
    }

    private var color: Color {
        switch freshness {
        case .live: .green
        case .recent: .orange
        case .old: .red
        case nil: .gray
        }
    }

    nonisolated static func label(for freshness: Freshness?) -> String {
        switch freshness {
        case .live: Strings.freshLive
        case .recent: Strings.freshRecent
        case .old: Strings.freshOld
        case nil: Strings.freshUnknown
        }
    }
}

/// What the panel shows while nobody else is in the list. An empty list means "nobody joined"
/// only when nothing blocks the search.
struct FriendsEmptyState: View {
    let model: AppModel

    var body: some View {
        if model.blocker != nil {
            Text(Strings.friendsEmptyBlocked).foregroundStyle(.secondary)
        } else if model.isStarting && !model.status.isRunning {
            HStack(spacing: 12) {
                ProgressView()
                Text(Strings.friendsStarting).foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
        } else {
            VStack(alignment: .leading, spacing: 12) {
                Text(model.isGroupCreator ? Strings.friendsEmptyCreator : Strings.friendsEmpty)
                    .foregroundStyle(.secondary)
                if model.isGroupCreator {
                    Button(Strings.showGroupCode) { model.showGroupCode() }
                        .buttonStyle(.borderedProminent)
                }
            }
        }
    }
}

#Preview("Nimeni încă") {
    FriendsEmptyState(model: AppModel(finder: DemoFriendFinder(name: "Mihai", inGroup: true, hasFriends: false)))
        .padding()
}
