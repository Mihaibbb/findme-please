import FriendFinderKit
import Foundation
import Observation
import UIKit
import UserNotifications

/// What the system says about notifications for this app.
enum NotificationPermission: Equatable {
    /// Not asked the system yet.
    case unknown
    case notDetermined
    case allowed
    case denied
}

/// The in-app banner for a ping that arrived while the app is open.
struct PingBanner: Equatable, Identifiable {
    let id = UUID()
    let friend: FriendID
    /// Name to show; never empty.
    let name: String
}

/// At most one notification per friend within `interval`. Pure, so it can be reasoned about alone.
struct PingThrottle {
    var interval: TimeInterval = 20
    private var lastAllowed: [FriendID: Date] = [:]

    /// True, and remembers `now`, when a notification for `friend` may go out.
    mutating func allow(_ friend: FriendID, at now: Date) -> Bool {
        if let last = lastAllowed[friend], now.timeIntervalSince(last) < interval, now >= last {
            return false
        }
        lastAllowed[friend] = now
        return true
    }
}

/// Owns everything about pings on the app side: consumes the finder's events for the life of the
/// app, shows the banner or a local notification, routes taps to a compass, and keeps the
/// "sent" cooldown of the "Vino la mine" button. The package only reports and sends the pings.
@MainActor @Observable
final class PingCenter: NSObject, UNUserNotificationCenterDelegate {
    static let bannerLifetime: TimeInterval = 20
    static let sentCooldown: TimeInterval = 10
    private nonisolated static let friendIDKey = "friendID"
    /// Ping notifications carry this prefix, so clearing them leaves announcements alone.
    private nonisolated static let pingIdentifierPrefix = "ping-"
    private static let explainedKey = "ff.pingExplained"

    /// The banner on screen, if any.
    private(set) var banner: PingBanner?
    /// When each friend's button becomes available again.
    private(set) var sentUntil: [FriendID: Date] = [:]
    private(set) var notificationPermission: NotificationPermission = .unknown
    /// False until the first ping was sent, so the one-line explanation shows once.
    private(set) var hasSentPing: Bool

    /// Set by the model: a friend's name from the friends list, for events that carry none.
    @ObservationIgnored var friendName: (FriendID) -> String? = { _ in nil }
    /// Set by the model: opens that friend's compass.
    @ObservationIgnored var openFriend: (FriendID) -> Void = { _ in }
    /// Set by the model: opens the announcements list. This class is the one notification
    /// delegate of the app, so it routes the taps on announcement notifications too.
    @ObservationIgnored var openAnnouncements: () -> Void = {}
    /// Set by the host's shell: opens the recap. A tap on the recap notification calls it; one
    /// that arrives before the shell is up waits for it. Observed: the Profil row shows only
    /// while there is a recap to open.
    var openRecap: (() -> Void)? {
        didSet {
            guard let openRecap, recapTapWaiting else { return }
            recapTapWaiting = false
            openRecap()
        }
    }
    @ObservationIgnored private var recapTapWaiting = false
    /// Set by the model: a tap on a seek notification tells the seeker the notice was seen.
    @ObservationIgnored var acknowledgeSeek: (FriendID) -> Void = { _ in }

    @ObservationIgnored private let finder: any FriendFinder
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let isInPreview = ProcessInfo.processInfo.environment["XCODE_RUNNING_FOR_PREVIEWS"] == "1"
    @ObservationIgnored private var throttle = PingThrottle()
    /// The last non-empty name seen for each friend, from the list or from a ping, so a friend who
    /// left the list can still be named.
    @ObservationIgnored private var knownNames: [FriendID: String] = [:]
    @ObservationIgnored private var eventsTask: Task<Void, Never>?
    @ObservationIgnored private var bannerTask: Task<Void, Never>?
    @ObservationIgnored private var cooldownTask: Task<Void, Never>?
    /// The main screen's announcement banner is in view; read by `willPresent` off the main actor.
    @ObservationIgnored private let announcementBannerInFront = LockedFlag()

    /// Kept up to date by the main screen.
    func setAnnouncementBannerInFront(_ value: Bool) {
        announcementBannerInFront.set(value)
    }

    init(finder: any FriendFinder, defaults: UserDefaults) {
        self.finder = finder
        self.defaults = defaults
        hasSentPing = defaults.bool(forKey: Self.explainedKey)
        super.init()
        if isInPreview {
            notificationPermission = .allowed
        } else {
            UNUserNotificationCenter.current().delegate = self
            Task { await refreshPermission() }
        }
        // Started once, here, and kept for the life of the app.
        eventsTask = Task { [weak self, finder] in
            for await event in finder.events {
                switch event {
                case let .pingReceived(from, name, _):
                    self?.receivePing(from: from, name: name)
                case .announcementReceived, .seekReceived, .seekSeen:
                    break
                }
            }
        }
    }

    // MARK: Sending

    func isCoolingDown(_ friend: FriendID, at now: Date) -> Bool {
        guard let until = sentUntil[friend] else { return false }
        return now < until
    }

    /// Sends "Vino la mine" to a friend. Ignored during the cooldown.
    func send(to friend: FriendID, now: Date = Date()) {
        guard !isCoolingDown(friend, at: now) else { return }
        sentUntil[friend] = now.addingTimeInterval(Self.sentCooldown)
        sentUntil = sentUntil.filter { $0.value > now }
        scheduleCooldownEnd()
        if !hasSentPing {
            hasSentPing = true
            defaults.set(true, forKey: Self.explainedKey)
        }
        Task { [finder] in await finder.ping(friend) }
    }

    /// Drops each cooldown entry when it ends, so every view that shows "Trimis" is refreshed
    /// by the change, also the swipe actions of the list, which have no clock of their own.
    private func scheduleCooldownEnd() {
        cooldownTask?.cancel()
        guard let next = sentUntil.values.min() else { return }
        cooldownTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(0, next.timeIntervalSinceNow) + 0.05))
            guard !Task.isCancelled, let self else { return }
            let now = Date()
            sentUntil = sentUntil.filter { $0.value > now }
            scheduleCooldownEnd()
        }
    }

    // MARK: Names

    /// Keeps the names of the friends in `friends`, for when they are gone from the list.
    func remember(_ friends: [FriendState]) {
        for friend in friends {
            let name = friend.name.trimmingCharacters(in: .whitespacesAndNewlines)
            if !name.isEmpty, knownNames[friend.id] != name { knownNames[friend.id] = name }
        }
    }

    func lastKnownName(_ friend: FriendID) -> String? {
        knownNames[friend]
    }

    // MARK: Receiving

    /// Haptic and in-app banner while the app is open, and always the local notification too:
    /// a sheet covers the banner, the system's own banner shows above any sheet.
    func receivePing(from friend: FriendID, name: String, isAppActive: Bool? = nil, now: Date = Date()) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let known = friendName(friend)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let remembered = knownNames[friend] ?? ""
        let shown = !trimmed.isEmpty ? trimmed : (!known.isEmpty ? known : (!remembered.isEmpty ? remembered : Strings.unknownFriend))
        if !trimmed.isEmpty { knownNames[friend] = trimmed }
        let active = isAppActive ?? (UIApplication.shared.applicationState == .active)
        if active {
            Haptics.notice()
            showBanner(PingBanner(friend: friend, name: shown))
        }
        if throttle.allow(friend, at: now) {
            deliverNotification(friend: friend, name: shown)
        }
    }

    private func showBanner(_ new: PingBanner) {
        bannerTask?.cancel()
        banner = new
        AccessibilityNotification.Announcement(Strings.pingBannerTitle(name: new.name)).post()
        bannerTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.bannerLifetime))
            guard !Task.isCancelled, self?.banner?.id == new.id else { return }
            self?.banner = nil
        }
    }

    func dismissBanner() {
        bannerTask?.cancel()
        banner = nil
        // The banner has been seen; the same ping must not wait in Notification Center.
        removeDeliveredPings()
    }

    private func deliverNotification(friend: FriendID, name: String) {
        deliver(title: Strings.pingBannerTitle(name: name), body: Strings.pingNotificationBody, friend: friend)
    }

    /// A local notification that opens `friend`'s compass when tapped. `extra` goes into the
    /// notification's user info (for example, the mark of a seek notification).
    func deliver(title: String, body: String, friend: FriendID, extra: [String: String] = [:]) {
        guard !isInPreview else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.threadIdentifier = friend.description
        content.userInfo = extra.merging([Self.friendIDKey: friend.description]) { $1 }
        let request = UNNotificationRequest(
            identifier: Self.pingIdentifierPrefix + UUID().uuidString, content: content, trigger: nil
        )
        UNUserNotificationCenter.current().add(request) { _ in }
    }

    // MARK: Permission

    /// Asks the system for notification permission. The system shows its prompt only once.
    func requestAuthorization() async {
        guard !isInPreview else { return }
        #if DEBUG
        // Screenshots: `-FFNoPrompts YES` keeps the system's permission box out of the picture.
        if UserDefaults.standard.bool(forKey: "FFNoPrompts") { return }
        #endif
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
        await refreshPermission()
    }

    func refreshPermission() async {
        guard !isInPreview else { return }
        notificationPermission = await Self.currentPermission()
    }

    private nonisolated static func currentPermission() async -> NotificationPermission {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        switch settings.authorizationStatus {
        case .notDetermined: return .notDetermined
        case .denied: return .denied
        default: return .allowed
        }
    }

    /// The person is looking at the app: pings that waited in Notification Center are stale now,
    /// and the permission may have changed in Settings.
    func appBecameActive() {
        guard !isInPreview else { return }
        removeDeliveredPings()
        Task { await refreshPermission() }
    }

    /// Removes the ping notifications waiting in Notification Center. Announcements stay: they
    /// are not stale when the app opens.
    private func removeDeliveredPings() {
        guard !isInPreview else { return }
        Task {
            let identifiers = await Self.deliveredPingIdentifiers()
            UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: identifiers)
        }
    }

    private nonisolated static func deliveredPingIdentifiers() async -> [String] {
        let delivered = await UNUserNotificationCenter.current().deliveredNotifications()
        return delivered.map(\.request.identifier).filter { $0.hasPrefix(pingIdentifierPrefix) }
    }

    // MARK: UNUserNotificationCenterDelegate

    /// A ping must never be silent, also while the app is in front on another screen. An
    /// announcement whose in-app banner is in view goes only to Notification Center, with the
    /// sound for an urgent one; behind a sheet or the compass it shows the system banner too.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        let info = notification.request.content.userInfo
        guard info[AnnouncementCenter.announcementIDKey] != nil, announcementBannerInFront.isSet else {
            completionHandler([.banner, .sound])
            return
        }
        let urgent = info[AnnouncementCenter.announcementUrgentKey] as? Bool ?? false
        completionHandler(urgent ? [.list, .sound] : [.list])
    }

    /// A tap on a ping notification opens that friend's compass; on an announcement, the list.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let info = response.notification.request.content.userInfo
        let text = info[Self.friendIDKey] as? String
        if info[RecapNotice.userInfoKey] != nil {
            Task { @MainActor in
                if let open = self.openRecap { open() } else { self.recapTapWaiting = true }
            }
        } else if info[AnnouncementCenter.announcementIDKey] != nil {
            Task { @MainActor in self.openAnnouncements() }
        } else if let text, let raw = UInt64(text, radix: 16) {
            let friend = FriendID(rawValue: raw)
            let isSeek = info[SeekCenter.notificationKey] != nil
            Task { @MainActor in
                // Opening the app from a seek notification counts as seeing it.
                if isSeek { self.acknowledgeSeek(friend) }
                self.openFriend(friend)
            }
        }
        completionHandler()
    }
}

/// A flag written on the main actor and read from any thread.
final class LockedFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false

    var isSet: Bool { lock.withLock { value } }
    func set(_ new: Bool) { lock.withLock { value = new } }
}
