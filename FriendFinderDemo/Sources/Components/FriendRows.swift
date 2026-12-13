import FriendFinderKit
import SwiftUI

/// One friend in the panel, as in Find My: the avatar, the name, the distance and "acum X", and
/// the freshness in words when the position is not live.
struct FriendRow: View {
    let place: FriendPlace

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { timeline in
            let now = timeline.date
            let freshness = place.friend.isPaused ? nil : place.friend.freshness(at: now)
            HStack(spacing: 12) {
                AvatarDisc(initials: place.initials, color: place.color, isOld: freshness == .old || freshness == nil, size: 44)
                    .opacity(freshness == .recent ? 0.7 : 1)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(place.name)
                        .ffHeading(16, relativeTo: .headline, uppercase: false)
                        .lineLimit(2)
                    Text(detail(now: now))
                        .ffLabel(large: true)
                        .foregroundStyle(.secondary)
                    VenueLine(friend: place.friend)
                    if let words = freshnessWords(freshness) {
                        Text(words)
                            .ffLabel()
                            .foregroundStyle(freshness == .old ? Color.white.opacity(0.85) : .secondary)
                    }
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
            .accessibilityElement(children: .combine)
        }
    }

    /// "180 m · acum 20 s", or why there is no position.
    private func detail(now: Date) -> String {
        // A paused friend has no position worth showing, however old the last one is.
        if place.friend.isPaused { return Strings.paused }
        guard place.friend.coordinate != nil, let updatedAt = place.friend.updatedAt else {
            return Strings.noPosition
        }
        let age = Strings.age(seconds: now.timeIntervalSince(updatedAt))
        guard let distance = place.distanceText else { return age }
        return Strings.distanceAndAge(distance: distance, age: age)
    }

    /// Only when it is not live: a live position needs no warning.
    private func freshnessWords(_ freshness: Freshness?) -> String? {
        switch freshness {
        case .recent: Strings.freshRecent
        case .old: Strings.freshOld
        case .live, nil: nil
        }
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
        // The system draws a swipe action's label in white: on the pink it would be 1.87:1, so
        // the action is dark grey (white on #303030 is 12:1) and the pink stays for small things.
        .tint(BrandTheme.color(hex: "#303030"))
        .disabled(sent)
    }
}

/// The visible "Vino la mine" button at the end of a friend's row in "Prieteni", the same action
/// and cooldown as the swipe, for people who do not know to swipe. A bare icon, 44 pt wide.
struct PingRowButton: View {
    let model: AppModel
    let friend: FriendID

    var body: some View {
        let sent = model.pings.isCoolingDown(friend, at: Date())
        Button {
            model.pings.send(to: friend)
        } label: {
            Image(systemName: sent ? "checkmark" : "hand.wave.fill")
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .disabled(sent)
        .accessibilityLabel(sent ? Strings.pingSent : Strings.pingButton)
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
                        .buttonStyle(.ffProminent)
                }
            }
        }
    }
}

private struct RowsPreview: View {
    @State private var model = AppModel(finder: DemoFriendFinder(name: "Mihai", inGroup: true, scene: .downtown))

    var body: some View {
        List(FriendPlaces.make(friends: model.friends, me: model.me)) { FriendRow(place: $0) }
    }
}

#Preview("Rânduri") {
    RowsPreview()
}

#Preview("Nimeni încă") {
    FriendsEmptyState(model: AppModel(finder: DemoFriendFinder(name: "Mihai", inGroup: true, hasFriends: false)))
        .padding()
}
