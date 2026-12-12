import ActivityKit
import FriendFinderKit
import Foundation
import Observation
import UIKit

/// Shows a Live Activity (lock screen, and the Dynamic Island on phones that have one) with an
/// arrow toward the friend the person has selected, for as long as the selection lasts.
///
/// It starts when a friend becomes selected (the moment the selected-friend card shows), updates
/// at most once a second and only when what is drawn changed, and ends at once when the selection
/// ends, the group is left or sharing stops. All local: no push, no server, no paid capability.
///
/// BACKGROUND: the app runs in the background only when Bluetooth or location wakes it, so
/// updates slow down or stop there. That is accepted. Every update sets `staleDate` 60 s ahead,
/// and the extension draws a state past it as "poziție veche" with the distance greyed, so a
/// frozen arrow is never presented as live.
///
/// The arrow is `CompassArrow.arrowTarget`, the same helper as the card's small arrow, and the
/// distance and bearing come from `FriendPlaces`, as on the card. Nothing here logs.
@MainActor @Observable
final class FriendSearchActivity {
    /// The "…" menu setting. Saved; on by default.
    var isEnabled: Bool {
        didSet { defaults.set(isEnabled, forKey: Self.enabledKey) }
    }

    /// At most one update per this many seconds: ActivityKit budgets updates.
    static let minimumInterval: TimeInterval = 1
    /// An unchanged state is sent again after this long, to push `staleDate` forward and
    /// refresh the age line.
    static let heartbeat: TimeInterval = 20
    /// How far ahead `staleDate` is set.
    static let staleAfter: TimeInterval = 60
    /// The arrow must turn by at least this much (degrees) before an update is worth sending.
    static let arrowStep = 3.0
    /// An ultra-wideband measurement older than this is not shown as precise.
    static let preciseFreshness: TimeInterval = 3
    /// Under this distance, ultra-wideband without a direction says "foarte aproape".
    static let preciseCloseMeters = 3.0

    @ObservationIgnored private weak var model: AppModel?
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var activity: Activity<FriendSearchAttributes>?
    @ObservationIgnored private var attributes: FriendSearchAttributes?
    @ObservationIgnored private var activeFriend: FriendID?
    /// A friend the system refused an activity for: not asked again until the selection changes.
    @ObservationIgnored private var refusedFriend: FriendID?
    @ObservationIgnored private var lastSent: (state: FriendSearchAttributes.ContentState, at: Date)?
    @ObservationIgnored private var wasClose = false
    @ObservationIgnored private var trailing: Task<Void, Never>?
    @ObservationIgnored private var heartbeatTask: Task<Void, Never>?
    /// Updates and the end go through one chain, so they reach ActivityKit in order.
    @ObservationIgnored private var chain: Task<Void, Never>?
    @ObservationIgnored private var streamTasks: [Task<Void, Never>] = []
    @ObservationIgnored private var terminationObserver: (any NSObjectProtocol)?
    @ObservationIgnored private var seekState: SeekState?

    private static let enabledKey = "ff.liveSearch.enabled"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        isEnabled = defaults.object(forKey: Self.enabledKey) as? Bool ?? true
    }

    /// Starts watching `model`. Call once, after the model is built.
    func attach(to model: AppModel) {
        self.model = model
        endLeftovers()
        let finder = model.finder
        streamTasks = [
            Task { [weak self] in
                for await value in finder.seeking { self?.seekState = value; self?.refresh() }
            },
        ]
        // Best effort: when the system ends the app, the activity goes with it. If this does not
        // get to run, `endLeftovers` ends it at the next launch and `staleDate` greys it before.
        terminationObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.willTerminateNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.end() }
        }
        track()
    }

    // MARK: Watching the model

    /// Re-arms itself after every change of what the activity draws: the selection, the friends,
    /// my position, my heading, the status and the setting.
    private func track() {
        guard let model else { return }
        withObservationTracking {
            _ = model.searchTarget
            _ = model.preciseSample
            _ = model.friends
            _ = model.me
            _ = model.heading.degrees
            _ = model.status
            _ = isEnabled
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.refresh()
                self?.track()
            }
        }
    }

    /// An activity left by an earlier run of the app (it survives the app) is ended at launch:
    /// nothing is selected yet, so it would point at nothing.
    private func endLeftovers() {
        let leftovers = Activity<FriendSearchAttributes>.activities
        guard !leftovers.isEmpty else { return }
        let handles = leftovers.map(ActivityHandle.init)
        Task { for old in handles { await old.activity.end(nil, dismissalPolicy: .immediate) } }
    }

    // MARK: Deciding

    /// The friend the activity should point at now, or `nil` when there should be none. It is the
    /// friend the person is looking for (open compass or selection), never the friend that
    /// ultra-wideband ranging picked by itself.
    private func target(_ model: AppModel) -> FriendState? {
        guard isEnabled, model.status.group != nil, model.status.isSharing,
              let id = model.searchTarget,
              let friend = model.friends.first(where: { $0.id == id }) else { return nil }
        return friend
    }

    /// Starts, updates or ends the activity so it matches the model. Cheap to call often.
    func refresh() {
        guard let model else { return }
        guard let friend = target(model) else {
            refusedFriend = nil
            end()
            return
        }
        let now = Date()
        let wanted = Self.attributes(for: friend)
        if activity != nil, wanted != attributes {
            // Another friend, or the friend got a name: the attributes cannot change in place.
            end()
        }
        if activity == nil {
            guard refusedFriend != friend.id else { return }
            guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
            start(wanted, state: makeState(model: model, friend: friend, now: now), friend: friend.id, now: now)
            return
        }
        let state = makeState(model: model, friend: friend, now: now)
        guard let last = lastSent else { return send(state, now: now) }
        let elapsed = now.timeIntervalSince(last.at)
        guard Self.differs(state, last.state) || elapsed >= Self.heartbeat else { return }
        let wait = Self.minimumInterval - elapsed
        if wait > 0 {
            // Too soon: one trailing refresh picks up the newest state when the second is over.
            guard trailing == nil else { return }
            trailing = Task { [weak self] in
                try? await Task.sleep(for: .seconds(wait))
                guard !Task.isCancelled else { return }
                self?.trailing = nil
                self?.refresh()
            }
            return
        }
        send(state, now: now)
    }

    // MARK: ActivityKit

    private func start(
        _ attributes: FriendSearchAttributes, state: FriendSearchAttributes.ContentState, friend: FriendID, now: Date
    ) {
        do {
            activity = try Activity.request(
                attributes: attributes,
                content: ActivityContent(state: state, staleDate: now.addingTimeInterval(Self.staleAfter)),
                pushType: nil
            )
            self.attributes = attributes
            activeFriend = friend
            lastSent = (state, now)
            startHeartbeat()
        } catch {
            // Refused (the person turned activities off, too many activities, app not in front).
            refusedFriend = friend
        }
    }

    private func send(_ state: FriendSearchAttributes.ContentState, now: Date) {
        guard let activity else { return }
        lastSent = (state, now)
        let content = ActivityContent(state: state, staleDate: now.addingTimeInterval(Self.staleAfter))
        let handle = ActivityHandle(activity: activity)
        let previous = chain
        chain = Task {
            await previous?.value
            await handle.activity.update(content)
        }
    }

    private func end() {
        trailing?.cancel()
        trailing = nil
        heartbeatTask?.cancel()
        heartbeatTask = nil
        wasClose = false
        lastSent = nil
        attributes = nil
        activeFriend = nil
        guard let activity else { return }
        self.activity = nil
        let handle = ActivityHandle(activity: activity)
        let previous = chain
        chain = Task {
            await previous?.value
            await handle.activity.end(nil, dismissalPolicy: .immediate)
        }
    }

    /// While an activity is up, looks again every 10 s, so an unchanged state is still sent every
    /// `heartbeat` seconds and `staleDate` stays ahead of the clock.
    private func startHeartbeat() {
        heartbeatTask?.cancel()
        heartbeatTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(10))
                guard !Task.isCancelled else { return }
                self?.refresh()
            }
        }
    }

    // MARK: State

    static func attributes(for friend: FriendState) -> FriendSearchAttributes {
        let first = friend.name.split(whereSeparator: \.isWhitespace).first.map(String.init)
        let place = FriendPlace(friend: friend, distance: nil, bearing: nil)
        return FriendSearchAttributes(friendName: first ?? Strings.unnamedFriend, colorIndex: place.colorIndex)
    }

    private func makeState(model: AppModel, friend: FriendState, now: Date) -> FriendSearchAttributes.ContentState {
        // The same distance and bearing as the card.
        let place = FriendPlaces.make(friends: [friend], me: model.me)[0]
        let heading = model.heading.degrees
        let fixAge = friend.updatedAt.map { max(0, Int(now.timeIntervalSince($0))) } ?? 0
        let seen = seekState?.friend == friend.id && seekState?.seenAt != nil

        // A fresh ultra-wideband measurement (`AppModel.preciseSample`) is exact and already
        // relative to the top of the phone.
        if let sample = model.preciseSample, sample.friend == friend.id,
           now.timeIntervalSince(sample.at) < Self.preciseFreshness {
            let distance = sample.range.distanceMeters
            return .init(
                distanceMeters: distance, arrowDegrees: sample.range.relativeDirectionDegrees,
                compassWord: distance < Self.preciseCloseMeters ? Strings.liveSearchCloseBy : "",
                fixAgeSeconds: 0, seen: seen, precise: true
            )
        }
        if friend.isPaused {
            return .init(
                distanceMeters: nil, arrowDegrees: nil, compassWord: Strings.liveSearchPaused,
                fixAgeSeconds: fixAge, seen: seen, precise: false
            )
        }
        guard let distance = place.distance, let bearing = place.bearing else {
            return .init(
                distanceMeters: nil, arrowDegrees: nil, compassWord: Strings.liveSearchNoPosition,
                fixAgeSeconds: fixAge, seen: seen, precise: false
            )
        }
        wasClose = CloseBy.isClose(
            distance: distance, myAccuracy: model.me.accuracyMeters, friendAccuracy: friend.accuracyMeters,
            freshness: friend.freshness(at: now), wasClose: wasClose
        )
        if wasClose {
            return .init(
                distanceMeters: distance, arrowDegrees: nil, compassWord: Strings.liveSearchCloseBy,
                fixAgeSeconds: fixAge, seen: seen, precise: false
            )
        }
        return .init(
            distanceMeters: distance,
            arrowDegrees: heading.map { CompassArrow.arrowTarget(bearing: bearing, heading: $0) },
            compassWord: Strings.liveSearchCompassWord(bearing: bearing),
            fixAgeSeconds: fixAge, seen: seen, precise: false
        )
    }

    /// True when `new` would draw differently from `old`: another distance as shown, an arrow
    /// that turned by `arrowStep` or more, a different word, or a changed flag. The age alone
    /// never counts; the heartbeat refreshes it.
    static func differs(_ new: FriendSearchAttributes.ContentState, _ old: FriendSearchAttributes.ContentState) -> Bool {
        if new.seen != old.seen || new.precise != old.precise || new.compassWord != old.compassWord { return true }
        switch (new.distanceMeters, old.distanceMeters) {
        case (nil, nil): break
        case let (a?, b?): if Strings.distance(meters: a) != Strings.distance(meters: b) { return true }
        default: return true
        }
        switch (new.arrowDegrees, old.arrowDegrees) {
        case (nil, nil): return false
        case let (a?, b?): return abs(Geo.relativeAngle(bearing: a, heading: b)) >= arrowStep
        default: return true
        }
    }
}

/// ActivityKit's `Activity` is not marked `Sendable` in the iOS 17 SDK, though its `update` and
/// `end` may be called from any context. This carries it into the task that calls them.
private struct ActivityHandle: @unchecked Sendable {
    let activity: Activity<FriendSearchAttributes>
}
