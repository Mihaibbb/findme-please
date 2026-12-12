import FriendFinderKit
import Observation

/// Mirrors the package's streams for SwiftUI and forwards user intents. No logic of its own.
@MainActor @Observable
final class AppModel {
    private(set) var friends: [FriendState] = []
    private(set) var me = SelfState()
    private(set) var status = FriendFinderStatus()
    private(set) var diagnostics = Diagnostics()
    /// Romanian message for the last failed action, if any.
    var errorMessage: String?
    /// QR text of the invite being shown, if any.
    var shownInvitePayload: String?

    @ObservationIgnored private let finder: any FriendFinder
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

    func start() {
        Task {
            do {
                try await finder.start()
            } catch {
                errorMessage = Strings.startFailed
            }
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
