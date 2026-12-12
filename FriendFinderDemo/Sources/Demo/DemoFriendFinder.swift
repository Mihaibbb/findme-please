import FriendFinderKit
import Foundation

/// In-app stand-in for the engine, with canned data. Used by previews and, in DEBUG builds, by the
/// `-FFDemoData YES` launch argument.
final class DemoFriendFinder: FriendFinder, @unchecked Sendable {
    /// Which canned friends to show.
    enum Scene {
        /// One friend walks slowly in a circle, one is stale, one is close by, one paused.
        case classic
        /// For the map: me at Piața Universității in Bucharest with a slowly turning heading;
        /// friends live at 40 m (moving) and 180 m, recent at 450 m, old at 900 m, and one paused.
        case downtown
    }

    private struct State {
        var status: FriendFinderStatus
        var invite: GroupInvite?
        var statusSubscribers: [UUID: AsyncStream<FriendFinderStatus>.Continuation] = [:]
        var eventSubscribers: [UUID: AsyncStream<FriendFinderEvent>.Continuation] = [:]
        /// Flips sharing back when a pause or a resume was given an end.
        var sharingTimer: Task<Void, Never>?
    }

    private static let center = Coordinate(latitude: 44.4268, longitude: 26.1025)
    private static let circleRadiusMeters = 150.0
    private let walkerID = FriendID(rawValue: 0xA1)
    private let staleID = FriendID(rawValue: 0xB2)
    private let myID = FriendID(rawValue: 0xC3)
    private let closeID = FriendID(rawValue: 0xD4)
    private let pausedID = FriendID(rawValue: 0xE5)
    private let parkID = FriendID(rawValue: 0xF6)
    private let farID = FriendID(rawValue: 0xC7)
    /// A public square, so screenshots show no one's real place.
    private static let downtownMe = Coordinate(latitude: 44.4355, longitude: 26.1025)
    /// How long after `ping` the demo reports a ping coming back, as a friend would.
    private static let pingEchoDelay: Duration = .seconds(4)

    /// A well-formed invite with a fixed, meaningless key. The demo never encrypts anything.
    static let demoInvitePayload = "ffk1:AUBBQkNERUZHSElKS0xNTk9QUVJTVFVWV1hZWltcXV5fBERlbW8"
    private static let demoInvite: GroupInvite = {
        guard let invite = try? GroupInvite(qrPayload: demoInvitePayload) else {
            preconditionFailure("The built-in demo invite must parse")
        }
        return invite
    }()

    private let hasFriends: Bool
    private let scene: Scene
    private let lock = NSLock()
    private var state: State

    /// - Parameters:
    ///   - name: Initial display name; empty shows the name screen.
    ///   - inGroup: Start already inside a group, running with every permission granted.
    ///   - hasFriends: Whether the canned friends are listed.
    ///   - scene: Which canned friends, and where I am.
    ///   - preset: Adjusts the initial status last, for example to preview a banner state.
    init(
        name: String = "",
        inGroup: Bool = false,
        hasFriends: Bool = true,
        scene: Scene = .classic,
        preset: (inout FriendFinderStatus) -> Void = { _ in }
    ) {
        var status = FriendFinderStatus(displayName: name)
        var invite: GroupInvite?
        if inGroup {
            status.group = GroupSummary(tag: GroupTag(rawValue: 0xF00D), myID: myID)
            status.isRunning = true
            status.bluetooth = .ready
            status.location = .whenInUse
            invite = Self.demoInvite
        }
        preset(&status)
        self.hasFriends = hasFriends
        self.scene = scene
        state = State(status: status, invite: invite)
    }

    // MARK: Lifecycle

    func start() async throws {
        update {
            $0.status.isRunning = true
            $0.status.bluetooth = .ready
            if $0.status.location != .always { $0.status.location = .whenInUse }
        }
    }

    func stop() {
        update { $0.status.isRunning = false }
    }

    func createGroup() -> GroupInvite {
        let invite = Self.demoInvite
        update {
            $0.invite = invite
            $0.status.group = GroupSummary(tag: GroupTag(rawValue: 0xF00D), myID: myID)
        }
        return invite
    }

    func join(_ invite: GroupInvite) throws {
        update {
            $0.invite = invite
            $0.status.group = GroupSummary(tag: GroupTag(rawValue: 0xF00D), myID: myID)
        }
    }

    func leaveGroup() {
        update { $0.invite = nil; $0.status.group = nil }
    }

    func currentInvite() -> GroupInvite? {
        current { $0.invite }
    }

    func setDisplayName(_ name: String) {
        update { $0.status.displayName = name }
    }

    // MARK: Streams

    var friends: AsyncStream<[FriendState]> {
        Self.ticking { [self] now in hasFriends ? friendStates(at: now) : [] }
    }

    var me: AsyncStream<SelfState> {
        Self.ticking { [self] now in selfState(at: now) }
    }

    var events: AsyncStream<FriendFinderEvent> {
        let id = UUID()
        return AsyncStream { continuation in
            lock.lock()
            state.eventSubscribers[id] = continuation
            lock.unlock()
            continuation.onTermination = { [weak self] _ in
                guard let self else { return }
                self.lock.lock()
                self.state.eventSubscribers[id] = nil
                self.lock.unlock()
            }
        }
    }

    var status: AsyncStream<FriendFinderStatus> {
        let id = UUID()
        return AsyncStream { continuation in
            lock.lock()
            continuation.yield(state.status)
            state.statusSubscribers[id] = continuation
            lock.unlock()
            continuation.onTermination = { [weak self] _ in
                guard let self else { return }
                self.lock.lock()
                self.state.statusSubscribers[id] = nil
                self.lock.unlock()
            }
        }
    }

    var diagnostics: AsyncStream<Diagnostics> {
        Self.ticking { now in Self.diagnostics(at: now) }
    }

    /// The demo has no crowd service: one empty snapshot.
    var crowd: AsyncStream<CrowdSnapshot> {
        AsyncStream { continuation in
            continuation.yield(.empty)
        }
    }

    // MARK: Ping and sharing

    /// The demo has no remote phones: a few seconds after a ping, that friend "pings back".
    func ping(_ friend: FriendID) async {
        guard let name = friendStates(at: Date()).first(where: { $0.id == friend })?.name else { return }
        Task { [weak self] in
            try? await Task.sleep(for: Self.pingEchoDelay)
            self?.emit(.pingReceived(from: friend, name: name, at: Date()))
        }
    }

    func setSharing(_ on: Bool, until: Date?) {
        let timer: Task<Void, Never>? = until.map { end in
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(max(0, end.timeIntervalSinceNow)))
                guard !Task.isCancelled else { return }
                self?.update {
                    $0.status.isSharing = !on
                    $0.status.sharingResumesAt = nil
                    $0.sharingTimer = nil
                }
            }
        }
        update {
            $0.sharingTimer?.cancel()
            $0.sharingTimer = timer
            $0.status.isSharing = on
            $0.status.sharingResumesAt = until
        }
    }

    /// Only remembered in the status: the demo has no crowd service.
    func setCrowdSharing(_ on: Bool) {
        update { $0.status.isCrowdSharing = on }
    }

    // MARK: Unused in the demo

    func setMeetingPoint(_ point: Coordinate) {}
    func sendSOS() async {}

    // MARK: Canned data

    private func selfState(at now: Date) -> SelfState {
        if scene == .downtown {
            // A slow turn, one lap every two minutes.
            let heading = (now.timeIntervalSinceReferenceDate * 3).truncatingRemainder(dividingBy: 360)
            return SelfState(coordinate: Self.downtownMe, accuracyMeters: 5, headingDegrees: heading, updatedAt: now)
        }
        let heading = (now.timeIntervalSinceReferenceDate * 8).truncatingRemainder(dividingBy: 360)
        return SelfState(
            coordinate: Coordinate(latitude: Self.center.latitude + 0.0006, longitude: Self.center.longitude - 0.0004),
            accuracyMeters: 5,
            headingDegrees: heading,
            updatedAt: now
        )
    }

    private func friendStates(at now: Date) -> [FriendState] {
        if scene == .downtown { return downtownFriends(at: now) }
        // One lap every 10 minutes.
        let angle = (now.timeIntervalSinceReferenceDate / 600) * 2 * .pi
        let metersPerDegree = 111_320.0
        let walkerPosition = Coordinate(
            latitude: Self.center.latitude + Self.circleRadiusMeters * sin(angle) / metersPerDegree,
            longitude: Self.center.longitude
                + Self.circleRadiusMeters * cos(angle) / (metersPerDegree * cos(Self.center.latitude * .pi / 180))
        )
        let me = selfState(at: now).coordinate ?? Self.center
        return [
            FriendState(
                id: walkerID, name: "Ana", coordinate: walkerPosition,
                updatedAt: now.addingTimeInterval(-12), source: .bluetooth,
                battery: 80, accuracyMeters: 8, isPaused: false
            ),
            FriendState(
                id: closeID, name: "Vlad",
                coordinate: Coordinate(latitude: me.latitude + 0.00003, longitude: me.longitude),
                updatedAt: now.addingTimeInterval(-3), source: .bluetooth,
                battery: 60, accuracyMeters: 6, isPaused: false
            ),
            FriendState(
                id: pausedID, name: "Maria", coordinate: nil,
                updatedAt: nil, source: .bridge,
                battery: nil, accuracyMeters: nil, isPaused: true
            ),
            FriendState(
                id: staleID, name: "Radu",
                coordinate: Coordinate(latitude: 44.4350, longitude: 26.0950),
                updatedAt: now.addingTimeInterval(-15 * 60), source: .bridge,
                battery: 35, accuracyMeters: 20, isPaused: false
            ),
        ]
    }

    private func downtownFriends(at now: Date) -> [FriendState] {
        let me = Self.downtownMe
        // Ana strolls round me, one lap every 15 minutes.
        let walkBearing = (now.timeIntervalSinceReferenceDate / 900 * 360).truncatingRemainder(dividingBy: 360)
        return [
            FriendState(
                id: walkerID, name: "Ana", coordinate: Self.offset(me, meters: 40, bearing: walkBearing),
                updatedAt: now.addingTimeInterval(-4), source: .bluetooth,
                battery: 80, accuracyMeters: 6, isPaused: false
            ),
            FriendState(
                id: parkID, name: "Ioana", coordinate: Self.offset(me, meters: 180, bearing: 55),
                updatedAt: now.addingTimeInterval(-20), source: .internet,
                battery: 64, accuracyMeters: 25, isPaused: false
            ),
            FriendState(
                id: staleID, name: "Radu", coordinate: Self.offset(me, meters: 450, bearing: 205),
                updatedAt: now.addingTimeInterval(-4 * 60), source: .bridge,
                battery: 35, accuracyMeters: 12, isPaused: false
            ),
            FriendState(
                id: farID, name: "Cristi", coordinate: Self.offset(me, meters: 900, bearing: 300),
                updatedAt: now.addingTimeInterval(-25 * 60), source: .internet,
                battery: 12, accuracyMeters: 30, isPaused: false
            ),
            FriendState(
                id: pausedID, name: "Maria", coordinate: nil,
                updatedAt: nil, source: .bluetooth,
                battery: nil, accuracyMeters: nil, isPaused: true
            ),
        ]
    }

    /// The point `meters` away from `origin` towards `bearing`; flat-earth, fine below a few km.
    private static func offset(_ origin: Coordinate, meters: Double, bearing: Double) -> Coordinate {
        let metersPerDegree = 111_320.0
        let radians = bearing * .pi / 180
        return Coordinate(
            latitude: origin.latitude + meters * cos(radians) / metersPerDegree,
            longitude: origin.longitude + meters * sin(radians) / (metersPerDegree * cos(origin.latitude * .pi / 180))
        )
    }

    /// Counters grow with wall-clock time; the log is a fixed script that ends with a tick-based line.
    private static func diagnostics(at now: Date) -> Diagnostics {
        let t = Int(now.timeIntervalSinceReferenceDate)
        let tick = t % 100_000
        let hello = now.addingTimeInterval(-90)
        return Diagnostics(
            links: [
                Diagnostics.Link(
                    id: "demo-link-1", role: .central,
                    rssi: -58 - (t % 7), writeLimit: 182, neighbourSession: "a1b2c3d4e5f60718"
                ),
                Diagnostics.Link(id: "demo-link-2", role: .peripheral, rssi: -81, writeLimit: 20),
            ],
            framesSent: tick,
            framesReceived: tick * 2 / 3,
            framesRelayed: tick / 5,
            framesDropped: tick / 40,
            lastBluetoothFrameAt: now.addingTimeInterval(-Double(t % 4)),
            lastInternetPacketAt: now.addingTimeInterval(-Double(t % 25)),
            lastInternetPublishAt: now.addingTimeInterval(-Double(t % 15)),
            lastInternetError: nil,
            recentLog: [
                "ble: central link opened demo-link-1",
                "ble: peripheral link opened demo-link-2",
                "ble: hello from a1b2c3d4 (\(hello.formatted(.iso8601.time(includingFractionalSeconds: false))))",
                "net: publish ok",
                "ble: frame relayed for 00000000000000b2",
                "net: packet received, \(tick % 60) pending",
            ]
        )
    }

    // MARK: Helpers

    /// A new stream per access: yields the current value now, then once a second.
    private static func ticking<Value: Sendable>(
        _ make: @escaping @Sendable (Date) -> Value
    ) -> AsyncStream<Value> {
        AsyncStream { continuation in
            let task = Task {
                while !Task.isCancelled {
                    continuation.yield(make(Date()))
                    try? await Task.sleep(for: .seconds(1))
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func emit(_ event: FriendFinderEvent) {
        lock.lock()
        let subscribers = Array(state.eventSubscribers.values)
        lock.unlock()
        for subscriber in subscribers { subscriber.yield(event) }
    }

    private func current<T>(_ read: (State) -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return read(state)
    }

    private func update(_ change: (inout State) -> Void) {
        lock.lock()
        change(&state)
        let status = state.status
        let subscribers = Array(state.statusSubscribers.values)
        lock.unlock()
        for subscriber in subscribers { subscriber.yield(status) }
    }
}
