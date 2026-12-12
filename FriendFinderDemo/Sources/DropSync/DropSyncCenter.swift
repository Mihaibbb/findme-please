import FriendFinderKit
import Foundation
import Observation
import SwiftUI
import UIKit
import UserNotifications

/// Owns Drop Sync on the app side: reads the drops the package verified, counts down to the next
/// one, lights the phone at its `fireAt` and puts everything back when it ends. Also the DJ
/// actions (send, passes) and this phone's settings. The package decides which drops are valid;
/// this only shows them.
///
/// Timing: each moment is armed with `DispatchWallTime`, i.e. on the wall clock the drop's
/// `fireAt` is expressed in, so phones whose clocks agree light up together. Nothing runs while
/// the app is in the background (iOS would not let it light the screen); a local notification
/// about 40 s before asks the person to open the app, and on return the drop resumes for the
/// time it has left.
///
/// The host app reaches it through `.dropSync(finder:)` on its root view; any screen can open
/// the DJ screen with `showsDJ = true` or call `send(...)` (for example the organizer's Regie).
@MainActor @Observable
final class DropSyncCenter {
    enum Phase: Equatable {
        case idle
        case countdown(Drop)
        case firing(Drop)
    }

    /// The countdown covers the screen from this long before `fireAt`.
    static let countdownWindow: TimeInterval = 60
    /// The local notification comes this long before `fireAt` (30 to 45 s asked).
    static let notificationLead: TimeInterval = 40
    /// Fade-in and fade-out of `DropEffect.slowFade`, at most; a third of a short drop.
    nonisolated static let longestFade: TimeInterval = 1.5

    private enum Keys {
        static let lights = "ff.drop.lights"
        static let torch = "ff.drop.torch"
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

    /// Full-screen colour and brightness. Off: only the vibration and the message.
    var lightsEnabled: Bool {
        didSet {
            defaults.set(lightsEnabled, forKey: Keys.lights)
            applyTorchForCurrentPhase()
        }
    }

    var torchEnabled: Bool {
        didSet {
            defaults.set(torchEnabled, forKey: Keys.torch)
            applyTorchForCurrentPhase()
        }
    }

    /// The person saw the light warning. Until then a drop lights the screen but not the torch.
    private(set) var warningAcknowledged: Bool

    @ObservationIgnored let syncing: (any DropSyncing)?
    @ObservationIgnored private let finder: any FriendFinder
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let lights = DropLightController()
    @ObservationIgnored private let overlay = DropOverlayWindow()
    @ObservationIgnored private let isInPreview = ProcessInfo.processInfo.environment["XCODE_RUNNING_FOR_PREVIEWS"] == "1"
    @ObservationIgnored private var tasks: [Task<Void, Never>] = []
    @ObservationIgnored private var timers: [DispatchWorkItem] = []
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var skipped: Set<UInt64> = []
    @ObservationIgnored private var notificationIDs: Set<String> = []
    @ObservationIgnored private var started = false

    init(finder: any FriendFinder, defaults: UserDefaults = .standard) {
        self.finder = finder
        self.syncing = finder as? DropSyncing
        self.defaults = defaults
        lightsEnabled = defaults.object(forKey: Keys.lights) as? Bool ?? true
        torchEnabled = defaults.object(forKey: Keys.torch) as? Bool ?? true
        warningAcknowledged = defaults.bool(forKey: Keys.warning)
    }

    /// Starts reading the streams; call once, when the root view appears.
    func start() {
        guard !started else { return }
        started = true
        if let syncing {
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

    var isAvailable: Bool { syncing != nil }

    /// Whether this phone may send a drop now: organizer mode, or a valid DJ pass.
    var canSend: Bool { isOrganizer || access.hasValidPass(at: Date()) }

    func acknowledgeWarning(disableLights: Bool) {
        warningAcknowledged = true
        defaults.set(true, forKey: Keys.warning)
        if disableLights { lightsEnabled = false }
        applyTorchForCurrentPhase()
    }

    /// The person does not want this drop: it neither counts down nor lights up here.
    func skip(_ drop: Drop) {
        skipped.insert(drop.id)
        removeNotification(for: drop.id)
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
        scheduleNotifications()
        reschedule()
    }

    /// Works out what the screen shows now and arms the next moment.
    private func reschedule() {
        cancelTimers()
        let now = Date()
        guard UIApplication.shared.applicationState != .background else {
            stopFiring()
            phase = .idle
            updateOverlay()
            return
        }
        guard let next = upcoming.first(where: { $0.endsAt > now && !skipped.contains($0.id) }) else {
            stopFiring()
            phase = .idle
            updateOverlay()
            return
        }
        if case .firing(let firing) = phase, firing.id != next.id { stopFiring() }

        if now >= next.fireAt {
            startFiring(next, now: now)
        } else if next.fireAt.timeIntervalSince(now) <= Self.countdownWindow {
            if phase != .countdown(next) { phase = .countdown(next) }
            arm(at: next.fireAt) { $0.reschedule() }
        } else {
            phase = .idle
            arm(at: next.fireAt.addingTimeInterval(-Self.countdownWindow)) { $0.reschedule() }
        }
        updateOverlay()
    }

    private func startFiring(_ drop: Drop, now: Date) {
        let alreadyFiring = phase == .firing(drop)
        if !alreadyFiring {
            phase = .firing(drop)
            lights.begin(brighten: lightsEnabled)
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

    /// Torch on only while firing, with lights and torch enabled and the warning seen; for a
    /// slow fade only while the colour is at full strength.
    private func applyTorchForCurrentPhase() {
        guard case .firing(let drop) = phase else {
            lights.setTorch(false)
            return
        }
        var on = lightsEnabled && torchEnabled && warningAcknowledged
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

    // MARK: - Notifications

    /// One local notification per drop, about 40 s before it; none for one skipped or ended.
    /// Needs no internet: the drop is already on the phone.
    private func scheduleNotifications() {
        guard !isInPreview else { return }
        let now = Date()
        var wanted: [String: Drop] = [:]
        for drop in upcoming where drop.fireAt > now && !skipped.contains(drop.id) {
            wanted["drop-\(String(drop.id, radix: 16))"] = drop
        }
        let stale = notificationIDs.subtracting(wanted.keys)
        if !stale.isEmpty {
            UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: Array(stale))
            notificationIDs.subtract(stale)
        }
        let isActive = UIApplication.shared.applicationState == .active
        for (id, drop) in wanted where !notificationIDs.contains(id) {
            let lead = drop.fireAt.timeIntervalSince(now)
            let trigger: UNNotificationTrigger?
            if lead > Self.notificationLead + 1 {
                trigger = UNTimeIntervalNotificationTrigger(timeInterval: lead - Self.notificationLead, repeats: false)
            } else if lead > 5, !isActive {
                trigger = nil // now
            } else {
                continue
            }
            let content = UNMutableNotificationContent()
            content.title = DropStrings.notificationTitle
            content.body = drop.message.isEmpty ? DropStrings.notificationBody : "\(drop.message) – \(DropStrings.notificationBody)"
            content.sound = .default
            content.threadIdentifier = "drops"
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: trigger)) { _ in }
            notificationIDs.insert(id)
        }
    }

    private func removeNotification(for dropID: UInt64) {
        let id = "drop-\(String(dropID, radix: 16))"
        guard notificationIDs.remove(id) != nil else { return }
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [id])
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
                let made = DropSyncCenter(finder: finder)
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
    }
}

extension View {
    /// Drop Sync for the whole app: the countdown and light overlay, and the DJ screen.
    /// Put it once on the root view.
    func dropSync(finder: any FriendFinder) -> some View {
        modifier(DropSyncHost(finder: finder))
    }
}
