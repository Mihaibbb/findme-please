import FriendFinderKit
import Foundation
import Observation
import SwiftUI
import UIKit

/// Owns Drop Sync on the app side: reads the drops the package verified, lights the phone at
/// their `fireAt` and puts everything back when they end. Also the DJ actions (send, passes) and
/// this phone's settings. The package decides which drops are valid; this only shows them.
///
/// What a phone does (DECISIONS 79): it takes part when the build has an organizer public key
/// and the person has not switched "Particip la Drop Sync" off (on by default). In the
/// foreground a drop covers the screen with its colour at full brightness for its duration, with
/// a small "×" to dismiss it; afterwards brightness and the idle timer are as they were. The
/// torch comes on only with the second switch, "Și lanterna" (off by default). In the
/// background nothing happens: iOS would not let the app light the screen, and a torch firing
/// in a pocket is a surprise. Before the person has seen the photosensitivity warning no drop
/// lights anything.
///
/// Timing: each moment is armed with `DispatchWallTime`, i.e. on the wall clock the drop's
/// `fireAt` is expressed in (the package already converted it from the shared "mesh time"), so
/// phones whose clocks agree light up together.
///
/// The host app reaches it through `.dropSync(finder:)` on its root view; any screen can open
/// the DJ screen with `showsDJ = true` or call `send(...)`; the settings page puts
/// `DropSyncSettingsRows` where it wants the two switches.
@MainActor @Observable
final class DropSyncCenter {
    enum Phase: Equatable {
        case idle
        case firing(Drop)
    }

    /// Fade-in and fade-out of `DropEffect.slowFade`, at most; a third of a short drop.
    nonisolated static let longestFade: TimeInterval = 1.5

    private enum Keys {
        static let participate = "ff.drop.participate"
        static let torch = "ff.drop.torchToo"
        static let warning = "ff.drop.warningAcknowledged"
    }

    private(set) var phase: Phase = .idle
    /// Verified drops that have not ended, soonest first.
    private(set) var upcoming: [Drop] = []
    private(set) var access = DropAccess()
    /// The clock correction between phones, for display only: the package already gives every
    /// drop time in this phone's own clock.
    private(set) var clockSync = DropClockSync()
    private(set) var isOrganizer = false
    /// The DJ screen is open.
    var showsDJ = false

    /// "Particip la Drop Sync". On by default; off means no colour, no vibration, no torch and
    /// no clock traffic from this phone (it still passes frames on, like any phone of the mesh).
    var participates: Bool {
        didSet {
            guard participates != oldValue else { return }
            defaults.set(participates, forKey: Keys.participate)
            syncing?.setDropParticipation(participates)
            if participates {
                reschedule()
            } else {
                cancelTimers()
                stopFiring()
                phase = .idle
                updateOverlay()
            }
        }
    }

    /// "Și lanterna". Off by default: a torch firing in a pocket is a surprise.
    var torchEnabled: Bool {
        didSet {
            defaults.set(torchEnabled, forKey: Keys.torch)
            applyTorchForCurrentPhase()
        }
    }

    /// The person saw the light warning. Until then a drop lights nothing.
    private(set) var warningAcknowledged: Bool

    @ObservationIgnored let syncing: (any DropSyncing)?
    @ObservationIgnored private let finder: any FriendFinder
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let organizerKeyConfigured: Bool
    @ObservationIgnored private let lights = DropLightController()
    @ObservationIgnored private let overlay = DropOverlayWindow()
    @ObservationIgnored private let isInPreview = ProcessInfo.processInfo.environment["XCODE_RUNNING_FOR_PREVIEWS"] == "1"
    @ObservationIgnored private var tasks: [Task<Void, Never>] = []
    @ObservationIgnored private var timers: [DispatchWorkItem] = []
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var skipped: Set<UInt64> = []
    @ObservationIgnored private var started = false

    /// - Parameter organizerKeyConfigured: whether the build has an organizer public key
    ///   (`Composition.organizerPublicKeyHex`); without it no drop can be verified and Drop Sync
    ///   is off.
    init(
        finder: any FriendFinder,
        defaults: UserDefaults = .standard,
        organizerKeyConfigured: Bool = Composition.organizerPublicKeyHex() != nil
    ) {
        self.finder = finder
        self.syncing = finder as? DropSyncing
        self.defaults = defaults
        self.organizerKeyConfigured = organizerKeyConfigured
        participates = defaults.object(forKey: Keys.participate) as? Bool ?? true
        torchEnabled = defaults.object(forKey: Keys.torch) as? Bool ?? false
        warningAcknowledged = defaults.bool(forKey: Keys.warning)
    }

    /// Starts reading the streams; call once, when the root view appears.
    func start() {
        guard !started else { return }
        started = true
        if let syncing {
            syncing.setDropParticipation(participates)
            tasks.append(Task { [weak self] in
                for await list in syncing.upcomingDrops { self?.receive(list) }
            })
            tasks.append(Task { [weak self] in
                for await value in syncing.dropAccess { self?.access = value }
            })
            tasks.append(Task { [weak self] in
                for await value in syncing.dropClock { self?.clockSync = value }
            })
        }
        tasks.append(Task { [weak self, finder] in
            for await status in finder.status {
                guard let self else { return }
                if self.isOrganizer != status.isOrganizer { self.isOrganizer = status.isOrganizer }
            }
        })
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reschedule() }
        })
        observers.append(center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.appDidEnterBackground() }
        })
    }

    // MARK: - State

    /// Drop Sync exists on this phone: the engine offers it and the build has an organizer key.
    var isAvailable: Bool { syncing != nil && organizerKeyConfigured }

    /// The warning has to be shown: the phone takes part and the person has not seen it yet.
    var needsWarning: Bool { isAvailable && participates && !warningAcknowledged }

    /// Whether this phone may send a drop now: organizer mode, or a valid DJ pass.
    var canSend: Bool { isOrganizer || access.hasValidPass(at: Date()) }

    /// The person read the warning and goes on taking part.
    func acknowledgeWarning() {
        warningAcknowledged = true
        defaults.set(true, forKey: Keys.warning)
        applyTorchForCurrentPhase()
        reschedule()
    }

    /// The person does not want the lights: the phone stops taking part. The warning comes
    /// again if they switch it back on.
    func declineWarning() {
        participates = false
    }

    /// The "×": this drop stops here, on this phone only.
    func dismiss(_ drop: Drop) {
        skipped.insert(drop.id)
        if case .firing(let firing) = phase, firing.id == drop.id { lights.end() }
        phase = .idle
        reschedule()
    }

    // MARK: - DJ actions

    /// Sends a drop through the package. The same call serves any screen (DJ screen, Regie).
    @discardableResult
    func send(fireAt: Date, duration: TimeInterval, color: DropColor, effect: DropEffect, message: String) -> Result<Drop, Error> {
        guard let syncing else { return .failure(DropError.notAllowed) }
        do {
            return .success(try syncing.sendDrop(fireAt: fireAt, duration: duration, color: color, effect: effect, message: message))
        } catch {
            return .failure(error)
        }
    }

    func makePass(artistName: String, hours: Int) -> Result<String, Error> {
        guard let syncing else { return .failure(DropError.notAllowed) }
        do {
            return .success(try syncing.makeDropPass(artistName: artistName, validFor: TimeInterval(hours) * 3600))
        } catch {
            return .failure(error)
        }
    }

    func unlock(code: String) -> Bool {
        syncing?.unlockDrops(code: code) ?? false
    }

    func lockAccess() {
        syncing?.lockDrops()
    }

    // MARK: - Scheduling

    private func receive(_ list: [Drop]) {
        guard list != upcoming else { return }
        upcoming = list
        skipped.formIntersection(list.map(\.id))
        reschedule()
    }

    /// Works out what the screen shows now and arms the next moment. In the background, or
    /// without taking part, or before the warning was seen, nothing is shown.
    private func reschedule() {
        cancelTimers()
        let now = Date()
        guard isAvailable, participates, warningAcknowledged,
              UIApplication.shared.applicationState != .background,
              let next = upcoming.first(where: { $0.endsAt > now && !skipped.contains($0.id) }) else {
            stopFiring()
            phase = .idle
            updateOverlay()
            return
        }
        if case .firing(let firing) = phase, firing.id != next.id { stopFiring() }

        if now >= next.fireAt {
            startFiring(next, now: now)
        } else {
            phase = .idle
            arm(at: next.fireAt) { $0.reschedule() }
        }
        updateOverlay()
    }

    private func startFiring(_ drop: Drop, now: Date) {
        let alreadyFiring = phase == .firing(drop)
        if !alreadyFiring {
            phase = .firing(drop)
            lights.begin()
            if now.timeIntervalSince(drop.fireAt) < 1 { lights.vibrate() }
        }
        let fade = Self.fadeDuration(for: drop)
        if drop.effect == .slowFade {
            // The torch comes on when the colour is full and goes off as it starts to fade out.
            arm(at: drop.fireAt.addingTimeInterval(fade)) { $0.applyTorchForCurrentPhase() }
            arm(at: drop.endsAt.addingTimeInterval(-fade)) { $0.applyTorchForCurrentPhase() }
        }
        applyTorchForCurrentPhase()
        arm(at: drop.endsAt) { center in
            center.stopFiring()
            center.phase = .idle
            center.reschedule()
        }
    }

    private func stopFiring() {
        if case .firing = phase { lights.end() }
    }

    /// Torch on only while firing, with the second switch on and the warning seen; for a slow
    /// fade only while the colour is at full strength.
    private func applyTorchForCurrentPhase() {
        guard case .firing(let drop) = phase else {
            lights.setTorch(false)
            return
        }
        var on = participates && torchEnabled && warningAcknowledged
        if on, drop.effect == .slowFade {
            let fade = Self.fadeDuration(for: drop)
            let now = Date()
            on = now >= drop.fireAt.addingTimeInterval(fade - 0.05) && now < drop.endsAt.addingTimeInterval(-fade)
        }
        lights.setTorch(on)
    }

    private func appDidEnterBackground() {
        // A torch left on in the background would stay on: put everything back now.
        cancelTimers()
        stopFiring()
        phase = .idle
        updateOverlay()
    }

    private func updateOverlay() {
        if phase == .idle {
            overlay.hide()
        } else if !isInPreview {
            overlay.show(center: self)
        }
    }

    private func arm(at date: Date, _ action: @escaping @MainActor @Sendable (DropSyncCenter) -> Void) {
        let delay = max(0, date.timeIntervalSinceNow)
        let item = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                action(self)
            }
        }
        timers.append(item)
        DispatchQueue.main.asyncAfter(wallDeadline: .now() + delay, execute: item)
    }

    private func cancelTimers() {
        for item in timers { item.cancel() }
        timers.removeAll()
    }

    /// How long a slow fade takes in and out: 1.5 s, or a third of a shorter drop.
    nonisolated static func fadeDuration(for drop: Drop) -> TimeInterval {
        min(longestFade, drop.duration / 3)
    }
}

// MARK: - Hosting

/// Creates the one `DropSyncCenter` of the app, puts it in the environment and presents the DJ
/// screen when asked.
private struct DropSyncHost: ViewModifier {
    let finder: any FriendFinder
    @State private var center: DropSyncCenter?

    func body(content: Content) -> some View {
        content
            .environment(center)
            .onAppear {
                guard center == nil else { return }
                // The demo stand-in has no organizer key to read; it is allowed to show Drop Sync.
                let made = DropSyncCenter(
                    finder: finder,
                    organizerKeyConfigured: Composition.organizerPublicKeyHex() != nil || finder is DemoFriendFinder
                )
                made.start()
                center = made
            }
            .sheet(isPresented: Binding(
                get: { center?.showsDJ ?? false },
                set: { center?.showsDJ = $0 }
            )) {
                if let center {
                    DropDJScreen(center: center)
                }
            }
            // Before the first drop: the photosensitivity warning, once.
            .alert(DropStrings.warningTitle, isPresented: Binding(
                get: { center?.needsWarning ?? false },
                set: { _ in }
            )) {
                Button(DropStrings.warningAccept) { center?.acknowledgeWarning() }
                Button(DropStrings.warningDecline, role: .cancel) { center?.declineWarning() }
            } message: {
                Text(DropStrings.warningText)
            }
    }
}

extension View {
    /// Drop Sync for the whole app: the light overlay, the first-time warning and the DJ screen.
    /// Put it once on the root view.
    func dropSync(finder: any FriendFinder) -> some View {
        modifier(DropSyncHost(finder: finder))
    }
}
