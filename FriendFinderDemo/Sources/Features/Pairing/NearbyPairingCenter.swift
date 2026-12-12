import FriendFinderKit
import Foundation
import Observation
import UIKit

/// Everything the "prin apropiere" sheet needs besides the finder: which step is shown, the name
/// of the other phone, the 60 s ring, and the haptics. The package does the pairing; nothing here
/// sees a key, a packet or the invite. The code lives only in the phase the sheet draws: it is
/// never copied, stored, logged or announced.
@MainActor @Observable
final class NearbyPairingCenter {
    /// The most a pairing mode stays open, as the package enforces it. Only the ring uses it.
    static let limit: TimeInterval = 60
    /// How long the result stays before the sheet closes to the map.
    static let resultDuration: Duration = .seconds(2.2)

    /// What the sheet shows.
    enum Step: Equatable {
        /// The joiner is in a group and must say it is fine to leave it.
        case askingToLeaveGroup
        case searching
        case found
        case code
        case waiting
        case done
        case failed(PairingFailure)
        /// The app went to the background: pairing mode needs the app in front.
        case leftTheApp
    }

    private(set) var role: PairingRole = .joiner
    /// The phase of the finder, as last reported while the sheet is in use.
    private(set) var phase: PairingPhase = .idle
    private(set) var step: Step = .searching
    /// When this attempt started, for the ring. `nil` before it starts.
    private(set) var startedAt: Date?
    /// The name the other phone gave, as received (cleaned when shown, see `PairingName`).
    private(set) var otherName: String?
    /// This person tapped "E același cod" in this attempt.
    private(set) var confirmed = false

    /// Set by the model: the group was joined through this sheet.
    @ObservationIgnored var didJoinGroup: () -> Void = {}
    /// Set by the model: closes the sheet and shows the map.
    @ObservationIgnored var closeToMap: () -> Void = {}

    @ObservationIgnored private let finder: any FriendFinder
    @ObservationIgnored private var streamTask: Task<Void, Never>?
    /// What the finder is told, in the order the person did it: a start and the cancel that follows
    /// it must not overtake each other, which two separate unstructured tasks could.
    private enum Command: Sendable {
        case start(PairingRole), confirm, reject, cancel
    }
    @ObservationIgnored private let commands: AsyncStream<Command>.Continuation
    @ObservationIgnored private var commandTask: Task<Void, Never>?
    @ObservationIgnored private var closeTask: Task<Void, Never>?
    /// While `true` the finder's phases are ignored: the person left the app and the attempt was
    /// ended by this center.
    @ObservationIgnored private var interrupted = false
    @ObservationIgnored private var isOpen = false

    init(finder: any FriendFinder) {
        self.finder = finder
        let (stream, continuation) = AsyncStream.makeStream(of: Command.self)
        commands = continuation
        commandTask = Task { [finder] in
            for await command in stream {
                switch command {
                case let .start(role): await finder.startPairing(role)
                case .confirm: await finder.confirmPairingCode()
                case .reject: await finder.rejectPairingCode()
                case .cancel: await finder.cancelPairing()
                }
            }
        }
        // One stream, opened once and read for the life of the app.
        streamTask = Task { [weak self, finder] in
            for await phase in finder.pairing { self?.receive(phase) }
        }
    }

    deinit { commands.finish() }

    private func send(_ command: Command) { commands.yield(command) }

    // MARK: Opening and closing

    /// Gets the sheet ready. A joiner who is in a group is asked first; otherwise the attempt starts.
    func open(_ role: PairingRole, asksToLeaveGroup: Bool) {
        self.role = role
        isOpen = true
        if asksToLeaveGroup {
            reset()
            step = .askingToLeaveGroup
        } else {
            begin()
        }
    }

    /// The person agreed to leave the group, or asked to try again.
    func begin() {
        reset()
        isOpen = true
        startedAt = Date()
        step = .searching
        let role = role
        send(.start(role))
    }

    /// The sheet went away, by a button or a swipe: ends whatever runs.
    func sheetClosed() {
        guard isOpen else { return }
        isOpen = false
        closeTask?.cancel()
        closeTask = nil
        send(.cancel)
        reset()
    }

    /// The app is no longer in front: pairing mode ends and the sheet says so.
    func appWentToBackground() {
        guard isOpen, step != .askingToLeaveGroup, step != .done else { return }
        if case .failed = step { return }
        interrupted = true
        step = .leftTheApp
        send(.cancel)
    }

    private func reset() {
        closeTask?.cancel()
        closeTask = nil
        interrupted = false
        phase = .idle
        startedAt = nil
        otherName = nil
        confirmed = false
        step = .searching
    }

    // MARK: The person's answers

    func confirmCode() {
        guard case .code = step else { return }
        confirmed = true
        step = .waiting
        send(.confirm)
    }

    func rejectCode() {
        guard case .code = step else { return }
        send(.reject)
    }

    /// "Anulează" and the close button: the sheet closes, and its disappearance ends the attempt.
    func cancelFromButton() {
        closeToMap()
    }

    // MARK: From the finder

    private func receive(_ new: PairingPhase) {
        guard isOpen, !interrupted, step != .askingToLeaveGroup else { return }
        let old = phase
        phase = new
        let previous = step
        switch new {
        case .idle, .searching:
            // `.idle` right after the start is the finder catching up.
            step = .searching
        case let .foundCandidate(name):
            otherName = name
            step = .found
            if previous != .found, previous != .code, previous != .waiting {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            }
        case let .showingCode(_, name):
            otherName = name
            step = .code
        case .waitingForOther:
            step = .waiting
        case .done:
            guard old != .done else { return }
            step = .done
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            if role == .joiner { didJoinGroup() }
            scheduleClose()
        case let .failed(failure):
            guard old != new else { return }
            step = .failed(failure)
            if failure != .cancelled { UINotificationFeedbackGenerator().notificationOccurred(.error) }
        }
        if step != previous { AccessibilityNotification.LayoutChanged().post() }
    }

    private func scheduleClose() {
        closeTask?.cancel()
        closeTask = Task { [weak self] in
            try? await Task.sleep(for: Self.resultDuration)
            guard !Task.isCancelled else { return }
            self?.closeToMap()
        }
    }

    /// The code to draw, only while a code is on screen.
    var code: String? {
        if case let .showingCode(code, _) = phase, step == .code { return code }
        return nil
    }
}
