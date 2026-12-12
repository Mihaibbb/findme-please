import FriendFinderKit
import Foundation
import Observation

/// A failed start, as far as the thrown error tells.
enum StartFailure: Equatable {
    /// Bluetooth or location was refused; Settings can fix it.
    case permission
    case other

    init(_ error: Error) {
        switch error as? FriendFinderError {
        case .bluetoothUnauthorized, .locationUnauthorized: self = .permission
        default: self = .other
        }
    }
}

/// How long a pause lasts, as offered in the pause menu.
enum PauseDuration: CaseIterable {
    case quarterHour
    case hour
    case untilResumed

    /// When sharing flips back on; `nil` for `untilResumed`.
    func end(from now: Date) -> Date? {
        switch self {
        case .quarterHour: now.addingTimeInterval(15 * 60)
        case .hour: now.addingTimeInterval(60 * 60)
        case .untilResumed: nil
        }
    }
}

/// The two ways the main screen shows friends.
enum MapViewKind: Hashable, CaseIterable {
    /// Apple Maps; needs the internet to load.
    case map
    /// Distance rings around me; needs no map data.
    case radar
}

/// Mirrors the package's streams for SwiftUI and forwards user intents. No logic of its own.
@MainActor @Observable
final class AppModel {
    private(set) var friends: [FriendState] = []
    private(set) var me = SelfState()
    private(set) var status = FriendFinderStatus()
    private(set) var diagnostics = Diagnostics()
    /// Romanian message for the last failed action, if any.
    var errorMessage: String?
    /// Why the last start the user asked for failed, if it did. Shown once, as an alert.
    var startFailure: StartFailure?
    /// True while `start()` runs, including while the system permission prompts are up.
    private(set) var isStarting = false
    /// QR text of the invite being shown, if any.
    var shownInvitePayload: String?
    /// Friends the friends screen has pushed on its navigation stack; a ping opens a compass here.
    var path: [FriendID] = []
    /// True once the person has finished the permissions screen. UI state only.
    private(set) var permissionsCompleted: Bool
    /// The permissions checklist sheet and the diagnostics sheet are open. Kept here, not in the
    /// views, so that opening a compass from a ping can close them.
    var showsPermissions = false
    var showsDiagnostics = false
    /// This phone created the group it is in (it did not join). UI state only: it decides who is
    /// told to show the code when the list is empty.
    private(set) var isGroupCreator: Bool
    /// The location hint was dismissed. Lasts until the app is launched again.
    var locationHintDismissed = false
    /// A short confirmation shown over the current screen, for example after joining a group.
    private(set) var notice: String?
    /// The friend selected on the map, the radar or the panel. Survives a visit to the compass.
    var selectedFriend: FriendID?
    /// Map or radar as the person chose with the switch; `nil` until they touch it, and then the
    /// app decides. Not saved: a relaunch lets the app decide again.
    var chosenView: MapViewKind?
    /// The friends panel shows the whole list instead of one row of chips.
    var friendsPanelExpanded = false
    /// The line that explains the radar was shown. Lasts until the app is launched again.
    var offlineRadarNoteSeen = false

    /// Received and sent pings, and the notifications around them.
    @ObservationIgnored let pings: PingCenter
    @ObservationIgnored let finder: any FriendFinder
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var streamTasks: [Task<Void, Never>] = []
    @ObservationIgnored private var noticeTask: Task<Void, Never>?

    private static let permissionsCompletedKey = "ff.permissionsCompleted"
    private static let groupCreatorKey = "ff.groupCreator"
    @ObservationIgnored private var askedNotificationsAtFriends = false

    init(finder: any FriendFinder, defaults: UserDefaults = .standard) {
        self.finder = finder
        self.defaults = defaults
        permissionsCompleted = defaults.bool(forKey: Self.permissionsCompletedKey)
        isGroupCreator = defaults.bool(forKey: Self.groupCreatorKey)
        pings = PingCenter(finder: finder, defaults: defaults)
        streamTasks = [
            Task { [weak self, finder] in
                for await value in finder.friends { self?.receive(friends: value) }
            },
            Task { [weak self, finder] in
                for await value in finder.me { self?.me = value }
            },
            Task { [weak self, finder] in
                for await value in finder.status { self?.status = value }
            },
            Task { [weak self, finder] in
                for await value in finder.diagnostics { self?.diagnostics = value }
            },
        ]
        pings.friendName = { [weak self] id in
            self?.friends.first { $0.id == id }?.name
        }
        pings.openFriend = { [weak self] id in self?.openCompass(id) }
    }

    /// What the main screen shows: the person's choice once they made one, otherwise the map
    /// while the internet works and the radar when it does not.
    var mapView: MapViewKind {
        chosenView ?? (status.internetReachable ? .map : .radar)
    }

    /// A friend's name from the list, or the last one known for a friend who left it.
    func friendName(_ id: FriendID) -> String? {
        if let name = friends.first(where: { $0.id == id })?.name, !name.isEmpty { return name }
        return pings.lastKnownName(id)
    }

    private func receive(friends value: [FriendState]) {
        friends = value
        pings.remember(value)
        if let selected = selectedFriend, !value.contains(where: { $0.id == selected }), path.isEmpty {
            selectedFriend = nil
        }
    }

    /// Called at launch: if a group was restored, start the transports again.
    func resumeIfInGroup() {
        if finder.currentInvite() != nil { start() }
    }

    /// Called when the app comes to the foreground: a user who fixed a permission or Bluetooth
    /// in Settings should not have to restart. Silent on failure, because the banner already
    /// explains what is wrong.
    func retryStartIfNeeded() {
        guard finder.currentInvite() != nil, !status.isRunning else { return }
        start(reportsFailure: false)
    }

    /// Called when the app comes to the foreground.
    func appBecameActive() {
        retryStartIfNeeded()
        pings.appBecameActive()
    }

    /// Starts the engine. Does nothing while an earlier start is still in flight.
    func start(reportsFailure: Bool = true) {
        guard !isStarting else { return }
        Task { await performStart(reportsFailure: reportsFailure) }
    }

    private func performStart(reportsFailure: Bool) async {
        guard !isStarting else { return }
        isStarting = true
        do {
            try await finder.start()
            startFailure = nil
        } catch {
            if reportsFailure { startFailure = StartFailure(error) }
        }
        isStarting = false
    }

    /// The "Continuă" button of the permissions screen: starts the engine, which makes the
    /// system ask for Bluetooth and location, then asks for notifications. One prompt at a time.
    func requestPermissions() {
        Task {
            await performStart(reportsFailure: false)
            await pings.requestAuthorization()
        }
    }

    /// For a person who was already in a group before the permissions screen existed: asks for
    /// notifications once, when the friends screen first appears. Waits for a start in flight,
    /// so two system prompts are never up together.
    func requestNotificationsIfNeeded() async {
        guard !permissionsCompleted, !askedNotificationsAtFriends else { return }
        await pings.refreshPermission()
        guard pings.notificationPermission == .notDetermined else { return }
        while isStarting {
            try? await Task.sleep(for: .milliseconds(500))
            if Task.isCancelled { return }
        }
        askedNotificationsAtFriends = true
        await pings.requestAuthorization()
    }

    func completePermissions() {
        permissionsCompleted = true
        defaults.set(true, forKey: Self.permissionsCompletedKey)
    }

    /// Opens a friend's compass from the friends screen, whatever is on the stack now.
    func openCompass(_ id: FriendID) {
        guard status.group != nil else { return }
        shownInvitePayload = nil
        showsPermissions = false
        showsDiagnostics = false
        pings.dismissBanner()
        // Coming back from the compass leaves this friend selected on the map.
        selectedFriend = id
        friendsPanelExpanded = false
        path = [id]
    }

    func pauseSharing(_ duration: PauseDuration) {
        finder.setSharing(false, until: duration.end(from: Date()))
    }

    func resumeSharing() {
        finder.setSharing(true, until: nil)
    }

    /// Shows `text` for a few seconds.
    func showNotice(_ text: String) {
        noticeTask?.cancel()
        notice = text
        noticeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            self?.notice = nil
        }
    }

    func setName(_ name: String) {
        finder.setDisplayName(name)
    }

    func createGroup() {
        shownInvitePayload = finder.createGroup().qrPayload
        setGroupCreator(true)
        start()
    }

    func join(qrText: String) {
        do {
            let invite = try GroupInvite(qrPayload: qrText)
            try finder.join(invite)
            setGroupCreator(false)
            showNotice(Strings.joinedGroup(inviter: invite.inviterName))
            start()
        } catch FriendFinderError.invalidInvite {
            errorMessage = Strings.invalidInvite
        } catch {
            errorMessage = Strings.joinFailed
        }
    }

    func showGroupCode() {
        shownInvitePayload = finder.currentInvite()?.qrPayload
    }

    func leaveGroup() {
        finder.leaveGroup()
        setGroupCreator(false)
        shownInvitePayload = nil
        showsPermissions = false
        showsDiagnostics = false
        selectedFriend = nil
        friendsPanelExpanded = false
        path = []
    }

    private func setGroupCreator(_ value: Bool) {
        isGroupCreator = value
        defaults.set(value, forKey: Self.groupCreatorKey)
    }
}
