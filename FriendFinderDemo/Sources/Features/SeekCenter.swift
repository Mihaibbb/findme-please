import FriendFinderKit
import Foundation
import Observation
import UIKit

/// An incoming search as the banner shows it.
struct SeekBanner: Equatable, Identifiable {
    let friend: FriendID
    /// Name to show; never empty.
    let name: String
    var id: FriendID { friend }
}

/// Owns everything about "te caută" and "a văzut" on the app side: mirrors the finder's streams,
/// starts and stops the search this person makes, and decides what an incoming search looks like
/// (banner while the app is in front, notification otherwise). The package sends and receives
/// the notices; nothing here touches a transport.
@MainActor @Observable
final class SeekCenter {
    /// Seek notifications carry this key next to the friend's id, so a tap can acknowledge.
    nonisolated static let notificationKey = "seek"
    static let announcesKey = "ff.announceSeeking"
    /// How long an acknowledged friend stays remembered after the finder dropped its entry, so a
    /// list that is still catching up after a relaunch does not ask again.
    private static let handledGrace: TimeInterval = 10

    /// The switch in the "…" menu. When off, selecting a friend tells nobody.
    var announces: Bool {
        didSet { defaults.set(announces, forKey: Self.announcesKey) }
    }
    /// The search this person started, as the finder reports it.
    private(set) var outgoing: SeekState?
    /// Who is looking for this person.
    private(set) var incoming: [IncomingSeek] = []
    /// The app is in front. Set by the main screen from the scene phase.
    var isAppActive = true
    /// Friends whose search was acknowledged, with the time of the answer.
    private var handled: [FriendID: Date] = [:]

    /// Set by the model: a friend's name from the list.
    @ObservationIgnored var friendName: (FriendID) -> String? = { _ in nil }
    /// Set by the model: shows that friend on the map.
    @ObservationIgnored var showFriend: (FriendID) -> Void = { _ in }
    /// Set by the model: sends a local notification. Title, body and the friend to open.
    @ObservationIgnored var notify: (_ title: String, _ body: String, _ friend: FriendID) -> Void = { _, _, _ in }

    @ObservationIgnored private let finder: any FriendFinder
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var tasks: [Task<Void, Never>] = []

    init(finder: any FriendFinder, defaults: UserDefaults) {
        self.finder = finder
        self.defaults = defaults
        announces = defaults.object(forKey: Self.announcesKey) as? Bool ?? true
        // Each stream is opened once, here, and read for the life of the app.
        tasks = [
            Task { [weak self, finder] in
                for await value in finder.seeking { self?.outgoing = value }
            },
            Task { [weak self, finder] in
                for await value in finder.incomingSeeks { self?.receive(incoming: value) }
            },
            Task { [weak self, finder] in
                for await event in finder.events {
                    switch event {
                    case let .seekReceived(from):
                        // Stronger than a notification: the person is being looked for right now.
                        SeekAlert.fire()
                        self?.receiveSeek(from: from)
                    case .seekSeen: self?.receiveSeen()
                    case .pingReceived, .announcementReceived: break
                    }
                }
            },
        ]
    }

    // MARK: Searching

    /// The person has kept `friend` selected: tell them.
    func begin(_ friend: FriendID) async {
        await finder.startSeeking(friend)
    }

    /// The selection ended or changed.
    func end() async {
        await finder.stopSeeking()
    }

    private func receiveSeen() {
        guard isAppActive else { return }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }

    // MARK: Being searched for

    /// The banner on screen: the first search that nobody answered yet, while the app is in front.
    var banner: SeekBanner? {
        guard isAppActive else { return nil }
        guard let seek = incoming.first(where: { !$0.acknowledged && handled[$0.from] == nil }) else { return nil }
        return SeekBanner(friend: seek.from, name: displayName(seek.from))
    }

    private func displayName(_ friend: FriendID) -> String {
        let name = friendName(friend)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return name.isEmpty ? Strings.unknownFriend : name
    }

    private func receive(incoming value: [IncomingSeek]) {
        incoming = value
        let now = Date()
        // An entry that the finder reports as acknowledged is answered for good, and my own note
        // is dropped: a new search by the same friend, a moment later, must show its banner. An
        // entry still unacknowledged keeps the note (the answer is on its way); a friend without
        // an entry keeps it only for the grace period.
        handled = handled.filter { friend, answeredAt in
            if let entry = value.first(where: { $0.from == friend }) { return !entry.acknowledged }
            return now.timeIntervalSince(answeredAt) < Self.handledGrace
        }
    }

    /// Once per search, from the finder: a haptic and a spoken line while the app is in front (the
    /// banner is the visible part), a local notification when it is not.
    private func receiveSeek(from friend: FriendID) {
        let name = displayName(friend)
        if isAppActive {
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            AccessibilityNotification.Announcement(Strings.seekIncomingTitle(name: name)).post()
        } else {
            notify(Strings.seekIncomingTitle(name: name), Strings.seekNotificationBody, friend)
        }
    }

    /// "Am văzut", a tap on the notification or "Arată-mi": tells the seeker, once per search.
    func acknowledge(_ friend: FriendID) {
        guard handled[friend] == nil else { return }
        handled[friend] = Date()
        Task { [finder] in await finder.acknowledgeSeek(from: friend) }
    }

    /// "Arată-mi": selects the friend on the map and acknowledges.
    func show(_ friend: FriendID) {
        acknowledge(friend)
        showFriend(friend)
    }
}
