import FriendFinderKit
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

    @ObservationIgnored let finder: any FriendFinder
    @ObservationIgnored private var streamTasks: [Task<Void, Never>] = []

    init(finder: any FriendFinder) {
        self.finder = finder
        streamTasks = [
            Task { [weak self, finder] in
                for await value in finder.friends { self?.friends = value }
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

    /// Starts the engine. Does nothing while an earlier start is still in flight.
    func start(reportsFailure: Bool = true) {
        guard !isStarting else { return }
        isStarting = true
        Task {
            do {
                try await finder.start()
                startFailure = nil
            } catch {
                if reportsFailure { startFailure = StartFailure(error) }
            }
            isStarting = false
        }
    }

    func setName(_ name: String) {
        finder.setDisplayName(name)
    }

    func createGroup() {
        shownInvitePayload = finder.createGroup().qrPayload
        start()
    }

    func join(qrText: String) {
        do {
            try finder.join(try GroupInvite(qrPayload: qrText))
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
        shownInvitePayload = nil
    }
}
