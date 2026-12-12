import Foundation
@testable import FriendFinderKit
import FriendFinderHTTP
import FriendFinderNostr

/// Runs the real engine on this Mac and reports what it sees as JSON lines.
///
/// Concurrency: every mutable property is confined to `queue`. Timers and signal sources
/// fire on it; the engine is only read through its synchronous snapshots.
final class Node: @unchecked Sendable {
    private let options: Options
    private let engine: FriendFinderEngine
    private let here: Coordinate
    private let startedAt = Date()
    private let queue = DispatchQueue(label: "ffnode.monitor")
    private var sources: [DispatchSourceProtocol] = []

    // MARK: Queue-confined state

    private var bluetooth: BluetoothStatus?
    private var bluetoothEverReady = false
    private var internetReachable: Bool?
    private var linkCount: Int?
    private var neighbourCount: Int?
    private var accepted = 0
    private var lastAcceptedAt: Double?
    private var gaps: [(start: Double, length: Double)] = []
    private var friendSnapshots: [FriendID: FriendState] = [:]
    private var linksSeen: Set<String> = []
    private var pingsReceived = 0
    private var lastCrowd = CrowdSnapshot.empty
    private var lastPlaces = PlacesSnapshot.empty
    private var announcementsReceived = 0
    private var finished = false

    init(options: Options) {
        self.options = options
        here = Coordinate(latitude: options.latitude, longitude: options.longitude)

        let environment = StaticAppEnvironment()
        let link: LinkLayer
        if options.bluetooth {
            // Exactly as FriendFinderFactory: both roles share one Bluetooth queue.
            let bluetoothQueue = DispatchQueue(label: "app.findme.FriendFinderKit.bluetooth", qos: .userInitiated)
            link = CoreBluetoothLinkLayer(
                roles: [
                    BLECentralRole(queue: bluetoothQueue),
                    BLEPeripheralRole(queue: bluetoothQueue)
                ],
                queue: bluetoothQueue,
                environment: environment
            )
        } else {
            link = NoLinkLayer()
        }
        let internet: (any InternetTransport)?
        var crowd: (any CrowdService)?
        var venue: (any VenueService)?
        switch options.internet {
        case .none: internet = nil
        case .nostr: internet = NostrInternetTransport()
        case .backend:
            guard let url = options.backendURL else { preconditionFailure("--backend sets the URL") }
            let backend = BackendConfiguration(baseURL: url, apiKey: options.backendKey)
            internet = HTTPInternetTransport(configuration: backend)
            crowd = HTTPCrowdService(configuration: backend)
            venue = HTTPVenueService(configuration: backend)
        }
        var configuration = FriendFinderConfiguration()
        // Without --organizer-pubkey, a node given the code trusts the code's own key.
        configuration.organizerPublicKeyHex = options.organizerPublicKeyHex
            ?? options.organizerCode.map { OrganizerCredentials(code: $0).publicKeyHex }
        let timerQueue = DispatchQueue(label: "app.findme.FriendFinderKit.timers", qos: .utility)
        let store: GroupStore = options.statePath.map {
            JSONFileGroupStore(url: URL(fileURLWithPath: $0))
        } ?? MemoryGroupStore()
        engine = FriendFinderEngine(
            configuration: configuration,
            dependencies: FriendFinderEngine.Dependencies(
                link: link,
                location: FixedLocationSource(coordinate: here),
                store: store,
                environment: environment,
                clock: SystemWallClock(),
                scheduler: DispatchMeshScheduler(queue: timerQueue),
                internet: internet,
                crowd: crowd,
                venue: venue
            )
        )
    }

    /// Sets up the group, starts the engine and the monitors. Returns at once.
    func run() {
        queue.async { self.setUp() }
    }

    private var now: Double { Date().timeIntervalSince(startedAt) }

    private func emit(_ event: String, _ fields: [(String, JSON)] = []) {
        EventOutput.write(t: now, event: event, fields)
    }

    // MARK: - Setup (queue)

    private func setUp() {
        engine.setDisplayName(options.name)
        var invite: GroupInvite?
        switch options.group {
        case .create:
            if engine.currentStatus().group != nil {
                Diagnostic.print("--create replaces the group stored in the state file")
            }
            invite = engine.createGroup()
        case .join(let text):
            do {
                try engine.join(GroupInvite(qrPayload: text))
            } catch {
                Diagnostic.print("the invite text is not valid")
                exit(64)
            }
        case .stored:
            guard engine.currentStatus().group != nil else {
                Diagnostic.print("the state file holds no group: give --create or --join")
                exit(64)
            }
        }
        if !engine.currentStatus().isSharing {
            // A pause stored by an earlier --pause-after run must not carry over.
            engine.setSharing(true, until: nil)
        }
        // Like sharing, the crowd consent of an earlier run does not carry over.
        engine.setCrowdSharing(options.crowdShare)
        // Nor does organizer mode: only --organizer-code unlocks it.
        engine.lockOrganizer()
        if let code = options.organizerCode, !engine.unlockOrganizer(code: code) {
            Diagnostic.print("the organizer code does not match the organizer public key")
            exit(64)
        }

        let status = engine.currentStatus()
        emit("started", [
            ("session", .string(engine.sessionID.description)),
            ("hasGroup", .bool(status.group != nil)),
            ("memberId", status.group.map { .string($0.myID.description) } ?? .null),
            ("groupTag", status.group.map { .string($0.tag.hexString) } ?? .null),
            ("groupFrom", .string(groupOrigin)),
            ("statePersisted", .bool(options.statePath != nil)),
            ("bluetoothEnabled", .bool(options.bluetooth)),
            ("internet", .string(options.internet.rawValue)),
            ("crowdAvailable", .bool(status.crowdAvailable)),
            ("crowdSharing", .bool(status.isCrowdSharing)),
            ("announcementsAvailable", .bool(status.announcementsAvailable)),
            ("venueAvailable", .bool(status.venueAvailable)),
            ("organizer", .bool(status.isOrganizer))
        ])
        if let invite {
            // Prints the group key: acceptable only because this is a throwaway test group.
            emit("invite", [("text", .string(invite.qrPayload))])
        }

        let engine = self.engine
        let events = engine.events
        Task { [weak self] in
            for await event in events {
                guard let self else { return }
                self.queue.async { self.received(event) }
            }
        }
        let crowd = engine.crowd
        Task { [weak self] in
            for await snapshot in crowd {
                guard let self else { return }
                self.queue.async { self.crowdChanged(snapshot) }
            }
        }
        let places = engine.places
        Task { [weak self] in
            for await snapshot in places {
                guard let self else { return }
                self.queue.async { self.placesChanged(snapshot) }
            }
        }
        Task {
            do {
                try await engine.start()
            } catch {
                Diagnostic.print("engine refused to start: \(error)")
            }
        }

        addTimer(every: 0.2) { $0.poll() }
        addTimer(every: 10, initialDelay: 10) { $0.emitCounters() }
        if let duration = options.duration {
            addTimer(once: duration) { $0.finish(reason: "duration") }
        }
        if let pauseAfter = options.pauseAfter {
            addTimer(once: pauseAfter) { $0.pause() }
        }
        if options.announceText != nil {
            addTimer(once: options.announceAfter) { $0.announce() }
        }
        if let pingEvery = options.pingEvery {
            addTimer(every: pingEvery, initialDelay: pingEvery) { $0.pingFriends() }
        }
        for signalNumber in [SIGINT, SIGTERM] {
            signal(signalNumber, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: signalNumber, queue: queue)
            source.setEventHandler { [weak self] in
                self?.finish(reason: signalNumber == SIGINT ? "sigint" : "sigterm")
            }
            source.resume()
            sources.append(source)
        }
        Diagnostic.print("running; stop with Ctrl-C")
    }

    private var groupOrigin: String {
        switch options.group {
        case .create: return "created"
        case .join: return "joined"
        case .stored: return "stateFile"
        }
    }

    private func addTimer(every interval: TimeInterval, initialDelay: TimeInterval = 0, _ work: @escaping (Node) -> Void) {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + initialDelay, repeating: interval)
        timer.setEventHandler { [weak self] in
            guard let self, !self.finished else { return }
            work(self)
        }
        timer.resume()
        sources.append(timer)
    }

    private func addTimer(once delay: TimeInterval, _ work: @escaping (Node) -> Void) {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + delay)
        timer.setEventHandler { [weak self] in
            guard let self, !self.finished else { return }
            work(self)
        }
        timer.resume()
        sources.append(timer)
    }

    // MARK: - Monitoring (queue)

    private func poll() {
        let status = engine.currentStatus()
        let diagnostics = engine.currentDiagnostics()
        let counters = engine.currentGroupCounters()

        if status.bluetooth != bluetooth {
            bluetooth = status.bluetooth
            if status.bluetooth == .ready { bluetoothEverReady = true }
            emit("bluetooth", [("state", .string(String(describing: status.bluetooth)))])
        }

        if options.internet != .none, status.internetReachable != internetReachable {
            internetReachable = status.internetReachable
            emit("internet", [("reachable", .bool(status.internetReachable))])
        }

        linksSeen.formUnion(diagnostics.links.map(\.id))
        if diagnostics.links.count != linkCount {
            linkCount = diagnostics.links.count
            emit("link", [
                ("count", .int(diagnostics.links.count)),
                ("links", .array(diagnostics.links.map { link in
                    .object([
                        ("role", .string(link.role == .central ? "central" : "peripheral")),
                        ("rssi", .optional(link.rssi)),
                        ("writeLimit", .optional(link.writeLimit)),
                        ("hasNeighbour", .bool(link.neighbourSession != nil))
                    ])
                }))
            ])
        }

        if status.nearbyLinkCount != neighbourCount {
            neighbourCount = status.nearbyLinkCount
            emit("neighbour", [("count", .int(status.nearbyLinkCount))])
        }

        if counters.accepted > accepted {
            let t = now
            let gap = lastAcceptedAt.map { t - $0 }
            if let gap, let start = lastAcceptedAt {
                gaps.append((start: start, length: gap))
            }
            let quietThreshold = Double(options.quietMillis) / 1000
            accepted = counters.accepted
            lastAcceptedAt = t
            emit("packet", [
                ("total", .int(counters.accepted)),
                ("gap", .optional(gap, decimals: 3)),
                ("quiet", .bool((gap ?? 0) > quietThreshold))
            ])
        }

        let date = Date()
        for friend in engine.currentFriends() where friendSnapshots[friend.id] != friend {
            friendSnapshots[friend.id] = friend
            emitFriend(friend, at: date)
        }
    }

    /// Never prints the friend's name or coordinate: only the distance from this node's point.
    private func emitFriend(_ friend: FriendState, at date: Date) {
        let distance = friend.coordinate.map { Geo.distanceMeters(from: here, to: $0) }
        let source: String
        switch friend.source {
        case .bluetooth: source = "bluetooth"
        case .bridge: source = "bridge"
        case .internet: source = "internet"
        }
        emit("friend", [
            ("memberId", .string(friend.id.description)),
            ("nameKnown", .bool(!friend.name.isEmpty)),
            ("hasCoordinate", .bool(friend.coordinate != nil)),
            ("distanceM", .optional(distance, decimals: 1)),
            ("fixAgeS", .optional(friend.updatedAt.map { date.timeIntervalSince($0) }, decimals: 1)),
            ("accuracyM", .optional(friend.accuracyMeters, decimals: 0)),
            ("battery", .optional(friend.battery.map(Int.init))),
            ("source", .string(source)),
            ("paused", .bool(friend.isPaused))
        ])
    }

    private func emitCounters() {
        let diagnostics = engine.currentDiagnostics()
        let counters = engine.currentGroupCounters()
        emit("counters", [
            ("mesh", .object([
                ("sent", .int(diagnostics.framesSent)),
                ("received", .int(diagnostics.framesReceived)),
                ("relayed", .int(diagnostics.framesRelayed)),
                ("dropped", .int(diagnostics.framesDropped))
            ])),
            ("group", .object([
                ("accepted", .int(counters.accepted)),
                ("otherGroup", .int(counters.otherGroup)),
                ("decryptFailures", .int(counters.decryptFailures)),
                ("malformed", .int(counters.malformed)),
                ("replayed", .int(counters.replayed)),
                ("fromTheFuture", .int(counters.fromTheFuture)),
                ("tooOld", .int(counters.tooOld)),
                ("ownPackets", .int(counters.ownPackets)),
                ("sourceUpgrades", .int(counters.sourceUpgrades)),
                ("pingsForOthers", .int(counters.pingsForOthers)),
                ("pingEvents", .int(counters.pingEvents)),
                ("stalePings", .int(counters.stalePings))
            ])),
            ("internet", engine.currentInternetStatus().map(Self.internetCounters) ?? .null),
            ("announcements", Self.announcementCounters(engine.currentAnnouncementCounters())),
            ("venue", engine.currentVenueCounters().map { counters in
                .object([
                    ("placesFetches", .int(counters.placesFetches)),
                    ("placesFailures", .int(counters.placesFailures)),
                    ("announcementFetches", .int(counters.announcementFetches)),
                    ("announcementFailures", .int(counters.announcementFailures)),
                    ("uploadsDone", .int(counters.uploadsDone)),
                    ("uploadFailures", .int(counters.uploadFailures))
                ])
            } ?? .null),
            ("nearbyPhoneCount", .int(engine.currentStatus().nearbyPhoneCount)),
            ("crowd", engine.currentCrowdCounters().map { counters in
                .object([
                    ("reportsSent", .int(counters.reportsSent)),
                    ("reportFailures", .int(counters.reportFailures)),
                    ("fetchesDone", .int(counters.fetchesDone)),
                    ("fetchFailures", .int(counters.fetchFailures))
                ])
            } ?? .null)
        ])
    }

    /// The crowd layer changed. Cell IDs are printed: this node's position is a fixed public
    /// test point, so the cells around it reveal nothing about a person.
    private func crowdChanged(_ snapshot: CrowdSnapshot) {
        guard !finished, snapshot != lastCrowd else { return }
        lastCrowd = snapshot
        emit("crowd", [
            ("total", .int(snapshot.total)),
            ("cells", .int(snapshot.cells.count)),
            ("top", .array(snapshot.cells.prefix(5).map { state in
                .object([
                    ("cell", .string(state.cell.id)),
                    ("count", .int(state.count)),
                    ("level", .string(String(describing: state.level)))
                ])
            }))
        ])
    }

    private static func announcementCounters(_ counters: FriendFinderEngine.AnnouncementCounters) -> JSON {
        .object([
            ("completed", .int(counters.completed)),
            ("stored", .int(counters.stored)),
            ("duplicates", .int(counters.duplicates)),
            ("invalid", .int(counters.invalid)),
            ("ignoredWithoutKey", .int(counters.ignoredWithoutKey)),
            ("rejected", .int(counters.rejected)),
            ("rounds", .int(counters.rounds)),
            ("framesSent", .int(counters.framesSent))
        ])
    }

    /// The courier's counters; no payload, no tag.
    private static func internetCounters(_ status: InternetCourierStatus) -> JSON {
        let reachability: String
        switch status.reachability {
        case .unknown: reachability = "unknown"
        case .reachable: reachability = "reachable"
        case .unreachable: reachability = "unreachable"
        }
        return .object([
            ("reachability", .string(reachability)),
            ("published", .int(status.counters.published)),
            ("bridged", .int(status.counters.bridged)),
            ("fetched", .int(status.counters.fetched)),
            ("duplicates", .int(status.counters.duplicates)),
            ("dropped", .int(status.counters.dropped)),
            ("failures", .int(status.counters.failures))
        ])
    }

    /// Pings every known friend; the engine sends three copies of each.
    private func pingFriends() {
        let friends = engine.currentFriends().map(\.id)
        let engine = self.engine
        Task {
            for friend in friends {
                await engine.ping(friend)
            }
        }
        emit("pingSent", [("friends", .int(friends.count))])
    }

    /// Only the sender's member ID is printed: never the name.
    private func received(_ event: FriendFinderEvent) {
        guard !finished else { return }
        switch event {
        case .pingReceived(let from, _, let at):
            pingsReceived += 1
            emit("ping", [
                ("from", .string(from.description)),
                ("ageS", .number(Date().timeIntervalSince(at), decimals: 1))
            ])
        case .announcementReceived(let announcement):
            announcementsReceived += 1
            emit("announcement", Self.announcementFields(announcement, showText: options.showText))
        case .seekReceived(let from):
            emit("seekReceived", [("from", .string(from.description))])
        case .seekSeen(let by):
            emit("seekSeen", [("by", .string(by.description))])
        }
    }

    /// No text unless `showText` (`--show-text`): the text is test data, but stays off by default.
    private static func announcementFields(_ announcement: Announcement, showText: Bool) -> [(String, JSON)] {
        var fields: [(String, JSON)] = [
            ("id", .string(announcement.idHex)),
            ("kind", .int(Int(announcement.kind.rawValue))),
            ("ageS", .number(Date().timeIntervalSince(announcement.issuedAt), decimals: 1)),
            ("textLength", .int(announcement.text.utf8.count))
        ]
        if showText {
            fields.append(("text", .string(announcement.text)))
        }
        return fields
    }

    /// `--announce`: signs and sends the announcement. Never prints the code.
    private func announce() {
        guard let text = options.announceText else { return }
        let kind = AnnouncementKind(rawValue: options.announceKind) ?? .information
        let minutes = options.announceValidMinutes
        let engine = self.engine
        Task { [weak self] in
            let fields: [(String, JSON)]
            let event: String
            do {
                let sent = try await engine.sendAnnouncement(text: text, kind: kind, validMinutes: minutes)
                event = "announcementSent"
                fields = [
                    ("id", .string(sent.idHex)),
                    ("kind", .int(Int(sent.kind.rawValue))),
                    ("validMinutes", .int(minutes)),
                    ("textLength", .int(sent.text.utf8.count))
                ]
            } catch {
                event = "announcementFailed"
                fields = [("error", .string(String(describing: error)))]
            }
            guard let self else { return }
            self.queue.async { self.emit(event, fields) }
        }
    }

    /// The places changed. Never a place name: its length only (names are the organizer's
    /// test data, but the output stays content-free like everything else).
    private func placesChanged(_ snapshot: PlacesSnapshot) {
        guard !finished, snapshot.places != lastPlaces.places || snapshot.total != lastPlaces.total else { return }
        lastPlaces = snapshot
        emit("places", [
            ("count", .int(snapshot.places.count)),
            ("total", .int(snapshot.total)),
            ("top", .array(snapshot.places.prefix(5).map { place in
                .object([
                    ("nameLength", .int(place.name.count)),
                    ("category", .string(place.category.rawValue)),
                    ("count", .int(place.count)),
                    ("level", .string(String(describing: place.level)))
                ])
            }))
        ])
    }

    private func pause() {
        engine.setSharing(false, until: nil)
        emit("sharing", [("on", .bool(false))])
    }

    // MARK: - Exit (queue)

    private func finish(reason: String) {
        guard !finished else { return }
        poll()
        finished = true
        sources.forEach { $0.cancel() }
        let counters = engine.currentGroupCounters()
        engine.stop()

        let lengths = gaps.map(\.length).sorted()
        let longest = gaps.max { $0.length < $1.length }
        let median: Double? = lengths.isEmpty ? nil : lengths.count % 2 == 1
            ? lengths[lengths.count / 2]
            : (lengths[lengths.count / 2 - 1] + lengths[lengths.count / 2]) / 2
        let quietThreshold = Double(options.quietMillis) / 1000
        let quiet = gaps.filter { $0.length > quietThreshold }

        let exitCode: Int32 = !bluetoothEverReady ? 2 : (counters.accepted == 0 ? 3 : 0)
        emit("summary", [
            ("reason", .string(reason)),
            ("runTimeS", .number(now, decimals: 3)),
            ("packetsAccepted", .int(counters.accepted)),
            ("maxGapS", .optional(longest?.length, decimals: 3)),
            ("medianGapS", .optional(median, decimals: 3)),
            ("maxGapStartT", .optional(longest?.start, decimals: 3)),
            ("quietGaps", .int(quiet.count)),
            ("quietThresholdMs", .int(options.quietMillis)),
            ("linksSeen", .int(linksSeen.count)),
            ("friendsSeen", .int(friendSnapshots.count)),
            ("decryptFailures", .int(counters.decryptFailures)),
            ("pingsReceived", .int(pingsReceived)),
            ("announcementsReceived", .int(announcementsReceived)),
            ("bluetoothEverReady", .bool(bluetoothEverReady)),
            ("exitCode", .int(Int(exitCode)))
        ])
        exit(exitCode)
    }
}
