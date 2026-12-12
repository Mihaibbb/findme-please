import FriendFinderKit
import SwiftUI

struct FriendsScreen: View {
    @Bindable var model: AppModel
    @State private var confirmLeave = false

    private var showsLocationHint: Bool {
        model.status.location == .whenInUse && model.status.group != nil && !model.locationHintDismissed
    }

    var body: some View {
        NavigationStack(path: $model.path) {
            List {
                if model.status.isSharing {
                    Section { SharingMenu(model: model) }
                }
                if showsLocationHint {
                    Section {
                        LocationUpgradeHint(
                            onOpenSettings: { SystemSettings.open() },
                            onDismiss: { model.locationHintDismissed = true }
                        )
                    }
                }
                if model.friends.isEmpty {
                    emptyState
                }
                ForEach(model.friends) { friend in
                    NavigationLink(value: friend.id) {
                        FriendRow(friend: friend, me: model.me)
                    }
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        pingAction(for: friend)
                    }
                }
            }
            .connectionBanner(model)
            .pausedBanner(model)
            .task { await model.requestNotificationsIfNeeded() }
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
                        model.showsPermissions = true
                    } label: {
                        Image(systemName: "checkmark.shield")
                    }
                    .accessibilityLabel(Strings.permissionsOpen)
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
            .sheet(isPresented: $model.showsPermissions) {
                PermissionsScreen(model: model, finishTitle: Strings.done) { model.showsPermissions = false }
            }
        }
    }

    private func pingAction(for friend: FriendState) -> some View {
        let sent = model.pings.isCoolingDown(friend.id, at: Date())
        return Button {
            model.pings.send(to: friend.id)
        } label: {
            Label(sent ? Strings.pingSent : Strings.pingButton, systemImage: sent ? "checkmark" : "hand.wave.fill")
        }
        .tint(.blue)
        .disabled(sent)
    }
}

extension FriendsScreen {
    /// An empty list means "nobody joined" only when nothing blocks the search.
    @ViewBuilder
    fileprivate var emptyState: some View {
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

private struct FriendRow: View {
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

#Preview("Listă goală, cel care a creat grupul") {
    let defaults = UserDefaults(suiteName: "preview-creator") ?? .standard
    defaults.set(true, forKey: "ff.groupCreator")
    return FriendsScreen(model: AppModel(
        finder: DemoFriendFinder(name: "Mihai", inGroup: true, hasFriends: false), defaults: defaults
    ))
}

#Preview("Listă goală, Bluetooth oprit") {
    FriendsScreen(model: AppModel(
        finder: DemoFriendFinder(name: "Mihai", inGroup: true, hasFriends: false) { $0.bluetooth = .poweredOff }
    ))
}
