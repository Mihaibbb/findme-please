import FriendFinderKit
import Foundation
import Observation
import UIKit
import UserNotifications

/// Owns everything about organizer announcements on the app side: reads the list and the
/// "received" events for the life of the app, shows the banner while the app is open, posts one
/// local notification per announcement, and remembers which ones were read. The package verifies,
/// stores and relays them; this only shows them.
@MainActor @Observable
final class AnnouncementCenter {
    /// How long a banner that is not urgent stays up. An urgent one stays until dismissed.
    static let bannerLifetime: TimeInterval = 20
    /// The notification's `userInfo` key holding the announcement id, as 16 hex characters.
    nonisolated static let announcementIDKey = "announcementID"
    /// The notification's `userInfo` key saying whether the announcement is urgent.
    nonisolated static let announcementUrgentKey = "announcementUrgent"
    private static let readKey = "ff.announcementsRead"
    private static let notifiedKey = "ff.announcementsNotified"
    /// Enough to cover every announcement still valid; older ids are dropped.
    private static let rememberedLimit = 200

    /// Announcements valid now, newest first.
    private(set) var list: [Announcement] = []
    /// The banner on screen, if any.
    private(set) var banner: Announcement?
    /// Ids of announcements the person has seen in the list.
    private(set) var readIDs: Set<UInt64>

    /// Set by the model: whether announcements are configured at all. Without them nothing shows.
    @ObservationIgnored var isAvailable: () -> Bool = { false }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let isInPreview = ProcessInfo.processInfo.environment["XCODE_RUNNING_FOR_PREVIEWS"] == "1"
    /// Ids that already had their notification, so a relaunch or a second copy never posts again.
    @ObservationIgnored private var notifiedIDs: [UInt64]
    @ObservationIgnored private var listTask: Task<Void, Never>?
    @ObservationIgnored private var eventsTask: Task<Void, Never>?
    @ObservationIgnored private var bannerTask: Task<Void, Never>?
    /// Announcements received before the model knew whether announcements are on (its first
    /// status value); handled by `availabilityChanged()`. The engine reports each one only once.
    @ObservationIgnored private var waiting: [Announcement] = []

    init(finder: any FriendFinder, defaults: UserDefaults) {
        self.defaults = defaults
        readIDs = Set(Self.load(Self.readKey, from: defaults))
        notifiedIDs = Self.load(Self.notifiedKey, from: defaults)
        // Both started once, here, and kept for the life of the app.
        listTask = Task { [weak self, finder] in
            for await value in finder.announcements { self?.receive(list: value) }
        }
        eventsTask = Task { [weak self, finder] in
            for await event in finder.events {
                if case let .announcementReceived(announcement) = event {
                    self?.receive(announcement)
                }
            }
        }
    }

    /// The announcements the list page shows: `list` without the offers, which have their own
    /// section above it and never a banner, a haptic or a notification from here
    /// (`OfferCenter`, docs/DECISIONS.md 113).
    var plainList: [Announcement] {
        list.filter { Offer.parse($0) == nil }
    }

    /// Announcements in the list the person has not opened the list for.
    var unreadCount: Int {
        plainList.reduce(0) { $0 + (readIDs.contains($1.id) ? 0 : 1) }
    }

    // MARK: Receiving

    private func receive(list value: [Announcement]) {
        guard value != list else { return }
        list = value
        if let shown = banner, !value.contains(where: { $0.id == shown.id }) {
            // Expired while on screen.
            dismissBanner()
        }
    }

    /// A new announcement: the haptic and the banner while the app is open, and always the local
    /// notification too, because a sheet would cover the banner.
    func receive(_ announcement: Announcement, isAppActive: Bool? = nil) {
        guard isAvailable() else {
            // Kept until the status says; a few at most, they arrive one by one.
            waiting.removeAll { $0.id == announcement.id }
            waiting = Array((waiting + [announcement]).suffix(20))
            return
        }
        if !list.contains(where: { $0.id == announcement.id }) {
            // The list stream brings it too; until then it is already in the list and the badge.
            list.insert(announcement, at: list.firstIndex { $0.issuedAt <= announcement.issuedAt } ?? list.endIndex)
        }
        // An offer is in the list above and is shown in the Oferte section, which asks for
        // nearness first: no banner, no haptic and no notification here.
        guard Offer.parse(announcement) == nil else { return }
        let active = isAppActive ?? (UIApplication.shared.applicationState == .active)
        if active {
            Haptics.announcement(urgent: announcement.kind == .urgent)
            showBanner(announcement)
        }
        if !notifiedIDs.contains(announcement.id) {
            notifiedIDs.append(announcement.id)
            notifiedIDs = Array(notifiedIDs.suffix(Self.rememberedLimit))
            Self.save(notifiedIDs, Self.notifiedKey, to: defaults)
            deliverNotification(announcement)
        }
    }

    /// Called by the model on every status value: once announcements are on, the ones that
    /// arrived before are handled as if they arrived now.
    func availabilityChanged() {
        guard !waiting.isEmpty, isAvailable() else { return }
        let arrived = waiting
        waiting = []
        let now = Date()
        for announcement in arrived where announcement.isValid(at: now) { receive(announcement) }
    }

    private func showBanner(_ announcement: Announcement) {
        bannerTask?.cancel()
        banner = announcement
        AccessibilityNotification.Announcement(
            "\(Strings.announcementNotificationTitle(announcement.kind)). \(AnnouncementText.shown(announcement))"
        ).post()
        guard announcement.kind != .urgent else { return }
        bannerTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.bannerLifetime))
            guard !Task.isCancelled, self?.banner?.id == announcement.id else { return }
            self?.banner = nil
        }
    }

    func dismissBanner() {
        bannerTask?.cancel()
        banner = nil
    }

    /// The person opened the list: everything in it counts as read, and the banner goes.
    func markAllRead() {
        markRead(list.map(\.id), dismissesBanner: true)
    }

    /// The person opened the programme page: the programme changes in the list count as read,
    /// the other announcements stay unread until the list itself is opened. A banner that is not
    /// a programme change stays, because the person has not seen it.
    func markProgrammeChangesRead() {
        markRead(list.filter(AnnouncementText.isProgrammeChange).map(\.id), dismissesBanner: banner.map(AnnouncementText.isProgrammeChange) ?? false)
    }

    private func markRead(_ ids: [UInt64], dismissesBanner: Bool) {
        if dismissesBanner { dismissBanner() }
        guard !ids.allSatisfy(readIDs.contains) else { return }
        readIDs.formUnion(ids)
        // Only ids still listed are worth keeping; expired ones never come back.
        let kept = Array(readIDs.filter { id in list.contains { $0.id == id } })
        Self.save(kept, Self.readKey, to: defaults)
    }

    // MARK: Notification

    private func deliverNotification(_ announcement: Announcement) {
        guard !isInPreview else { return }
        let content = UNMutableNotificationContent()
        content.title = Strings.announcementNotificationTitle(announcement.kind)
        content.body = AnnouncementText.shown(announcement)
        content.sound = .default
        content.threadIdentifier = "announcements"
        content.userInfo = [Self.announcementIDKey: announcement.idHex, Self.announcementUrgentKey: announcement.kind == .urgent]
        // The id as identifier: the system itself keeps one notification per announcement.
        let request = UNNotificationRequest(identifier: "announcement-\(announcement.idHex)", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request) { _ in }
    }

    // MARK: Storage

    private static func load(_ key: String, from defaults: UserDefaults) -> [UInt64] {
        (defaults.stringArray(forKey: key) ?? []).compactMap { UInt64($0, radix: 16) }
    }

    private static func save(_ ids: [UInt64], _ key: String, to defaults: UserDefaults) {
        defaults.set(ids.map { String($0, radix: 16) }, forKey: key)
    }
}
