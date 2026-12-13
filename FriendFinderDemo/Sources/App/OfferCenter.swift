import FriendFinderKit
import Foundation
import Observation
import UserNotifications

/// Everything the attendee's phone does about offers (docs/DECISIONS.md, 112 and 113): which
/// offers are valid now, how big the person's group is, the nearness rule and the cap of three
/// notifications an hour, and the local counters. The package verifies and stores the signed
/// announcements that carry offers; this decides what the person is told and when.
///
/// All of it is on this phone. The position, the group size and the counters are never sent
/// anywhere and never logged.
@MainActor @Observable
final class OfferCenter {
    /// An offer notification is posted only when the phone is within this distance of the
    /// offer's place (a walk of two minutes). Without a venue place there is nothing to measure
    /// against, so such an offer only sits in the tab.
    nonisolated static let nearMeters = 150.0
    /// Offer notifications this phone posts in any hour, whatever the offers.
    nonisolated static let notificationsPerHour = 3
    private static let notifiedKey = "ff.offersNotified"
    private static let notificationTimesKey = "ff.offerNotificationTimes"
    private static let shownKey = "ff.offersShown"
    private static let openedKey = "ff.offersOpened"
    private static let rememberedLimit = 200

    /// The announcements valid now, from which the offers are read.
    private(set) var announcements: [Announcement] = []
    /// The offers valid now, newest first. Refreshed when the announcements change and at the
    /// very moment the next offer ends, so a card is gone as its countdown reaches zero.
    private(set) var validOffers: [Offer] = []
    /// The members of my group that this phone knows, me included.
    private(set) var groupSize = 1
    /// The organizer's places, to name an offer's place and to measure nearness.
    private(set) var places: [Place] = []
    /// Offers whose card was on screen at least once, and offers the person opened. Counted
    /// once per offer, on this phone, for a later aggregated report. Nothing is sent.
    private(set) var shownCount: Int
    private(set) var openedCount: Int

    /// Set by the model: whether announcements are configured at all.
    @ObservationIgnored var isAvailable: () -> Bool = { false }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let isInPreview = ProcessInfo.processInfo.environment["XCODE_RUNNING_FOR_PREVIEWS"] == "1"
    @ObservationIgnored private var position: Coordinate?
    @ObservationIgnored private var notifiedIDs: [UInt64]
    @ObservationIgnored private var shownIDs: [UInt64]
    @ObservationIgnored private var openedIDs: [UInt64]
    @ObservationIgnored private var cap: HourlyCap
    @ObservationIgnored private var tasks: [Task<Void, Never>] = []
    @ObservationIgnored private var refreshTask: Task<Void, Never>?

    init(finder: any FriendFinder, defaults: UserDefaults) {
        self.defaults = defaults
        notifiedIDs = Self.load(Self.notifiedKey, from: defaults)
        shownIDs = Self.load(Self.shownKey, from: defaults)
        openedIDs = Self.load(Self.openedKey, from: defaults)
        shownCount = shownIDs.count
        openedCount = openedIDs.count
        let times = (defaults.array(forKey: Self.notificationTimesKey) as? [Double] ?? []).map(Date.init(timeIntervalSince1970:))
        cap = HourlyCap(limit: Self.notificationsPerHour, times: times)
        // Own readers, opened once and kept for the life of the app, like the announcement center's.
        tasks = [
            Task { [weak self, finder] in
                for await value in finder.announcements { self?.receive(announcements: value) }
            },
            Task { [weak self, finder] in
                for await value in finder.me { self?.receive(position: value.bestCoordinate) }
            },
            Task { [weak self, finder] in
                for await value in finder.places { self?.receive(places: value.places) }
            },
            Task { [weak self, finder] in
                for await value in finder.friends { self?.receive(friendCount: value.count) }
            },
        ]
    }

    // MARK: What the screen shows

    /// Recomputes `validOffers` and sleeps until the next moment it can change: an offer ending,
    /// or one that has not started yet because this phone's clock is behind.
    private func refreshOffers(now: Date = Date()) {
        let current = Offer.valid(in: announcements, at: now)
        if current != validOffers { validOffers = current }
        refreshTask?.cancel()
        let upcoming = announcements
            .compactMap { Offer.parse($0) }
            .flatMap { [$0.expiresAt, $0.issuedAt.addingTimeInterval(-120)] }
            .filter { $0 > now }
            .min()
        guard let upcoming else { return }
        refreshTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(upcoming.timeIntervalSinceNow))
            guard !Task.isCancelled else { return }
            self?.refreshOffers()
        }
    }

    /// The place of a venue offer, while the venue data lists it.
    func place(of offer: Offer) -> Place? {
        guard case let .venue(id) = offer.place else { return nil }
        return places.first { $0.id == id }
    }

    /// The name to show for the offer's place: the venue place's name, else the organizer's own
    /// words; `nil` when the offer names none (or names a venue place this phone does not list).
    func placeName(of offer: Offer) -> String? {
        switch offer.place {
        case .venue: place(of: offer)?.name
        case let .label(label): label
        case .unspecified: nil
        }
    }

    func groupFit(of offer: Offer) -> Offer.GroupFit {
        offer.groupFit(groupSize: groupSize)
    }

    // MARK: Counters

    /// The card of `offer` was on screen. Counted once per offer.
    func noteShown(_ offer: Offer) {
        guard !shownIDs.contains(offer.id) else { return }
        shownIDs = Array((shownIDs + [offer.id]).suffix(Self.rememberedLimit))
        Self.save(shownIDs, Self.shownKey, to: defaults)
        shownCount = shownIDs.count
    }

    /// The person tapped the card of `offer`. Counted once per offer.
    func noteOpened(_ offer: Offer) {
        guard !openedIDs.contains(offer.id) else { return }
        openedIDs = Array((openedIDs + [offer.id]).suffix(Self.rememberedLimit))
        Self.save(openedIDs, Self.openedKey, to: defaults)
        openedCount = openedIDs.count
    }

    // MARK: Receiving

    private func receive(announcements value: [Announcement]) {
        guard value != announcements else { return }
        announcements = value
        refreshOffers()
        evaluate()
    }

    private func receive(position value: Coordinate?) {
        guard value != position else { return }
        position = value
        evaluate()
    }

    private func receive(places value: [Place]) {
        guard value != places else { return }
        places = value
        evaluate()
    }

    private func receive(friendCount: Int) {
        let size = friendCount + 1
        guard size != groupSize else { return }
        groupSize = size
        evaluate()
    }

    // MARK: Notification

    /// Posts a notification for each offer that is valid, not yet notified, near and fitting
    /// this group, while the cap of three an hour allows. An offer that has to wait for the cap
    /// is tried again at the next change of position, so it can still go out while it is valid.
    private func evaluate(now: Date = Date()) {
        guard isAvailable(), let position else { return }
        for offer in validOffers where offer.isValid(at: now) && !notifiedIDs.contains(offer.id) {
            guard let place = place(of: offer),
                  Geo.distanceMeters(from: position, to: place.coordinate) <= Self.nearMeters else { continue }
            // A group offer the group is too small for is not worth an interruption: it sits in the tab.
            if case .needsMore = groupFit(of: offer) { continue }
            guard cap.use(at: now) else { return }
            Self.save(cap.times.map(\.timeIntervalSince1970), Self.notificationTimesKey, to: defaults)
            notifiedIDs = Array((notifiedIDs + [offer.id]).suffix(Self.rememberedLimit))
            Self.save(notifiedIDs, Self.notifiedKey, to: defaults)
            deliverNotification(offer, placeName: place.name)
        }
    }

    private func deliverNotification(_ offer: Offer, placeName: String) {
        guard !isInPreview else { return }
        let content = UNMutableNotificationContent()
        content.title = Strings.offerNotificationTitle(place: placeName)
        content.body = offer.text
        content.threadIdentifier = "offers"
        // The announcement key, so that a tap opens the Anunțuri tab like any announcement does;
        // the Oferte section is at the top of it.
        content.userInfo = [AnnouncementCenter.announcementIDKey: offer.idHex]
        content.interruptionLevel = .active
        let request = UNNotificationRequest(identifier: "offer-\(offer.idHex)", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request) { _ in }
        // A notification that outlives its offer would lie: take it down when the offer ends,
        // while the app still runs. (An app that was suspended cannot; the card in the tab is gone anyway.)
        let identifier = request.identifier
        let remaining = offer.remaining(at: Date())
        guard remaining > 0 else { return }
        Task.detached {
            try? await Task.sleep(for: .seconds(remaining))
            UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [identifier])
        }
    }

    // MARK: Storage

    private static func load(_ key: String, from defaults: UserDefaults) -> [UInt64] {
        (defaults.stringArray(forKey: key) ?? []).compactMap { UInt64($0, radix: 16) }
    }

    private static func save(_ ids: [UInt64], _ key: String, to defaults: UserDefaults) {
        defaults.set(ids.map { String($0, radix: 16) }, forKey: key)
    }

    private static func save(_ times: [Double], _ key: String, to defaults: UserDefaults) {
        defaults.set(times, forKey: key)
    }
}
