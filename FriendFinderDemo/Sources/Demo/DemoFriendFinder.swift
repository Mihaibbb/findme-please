import FriendFinderKit
import Foundation

/// In-app stand-in for the engine, with canned data. Used by previews and, in DEBUG builds, by the
/// `-FFDemoData YES` launch argument.
final class DemoFriendFinder: FriendFinder, @unchecked Sendable {
    /// Which canned friends to show.
    enum Scene {
        /// One friend walks slowly in a circle, one is stale, one is close by, one paused.
        case classic
        /// For the map: me at Piața Universității in Bucharest with the phone's own heading;
        /// friends live at 40 m (moving) and 180 m, recent at 450 m, old at 900 m, and one paused.
        case downtown
        /// At the first venue in the app (HALO Events Center): friends in each hall, in the car park
        /// and 200 m away, and the crowd and places around the building. Falls back to `.downtown`
        /// positions when the app has no venue.
        case venue
    }

    private struct State {
        var status: FriendFinderStatus
        var invite: GroupInvite?
        var statusSubscribers: [UUID: AsyncStream<FriendFinderStatus>.Continuation] = [:]
        var eventSubscribers: [UUID: AsyncStream<FriendFinderEvent>.Continuation] = [:]
        /// Flips sharing back when a pause or a resume was given an end.
        var sharingTimer: Task<Void, Never>?
        /// Newest first; expired ones are filtered out when read.
        var announcements: [Announcement] = []
        var announcementSubscribers: [UUID: AsyncStream<[Announcement]>.Continuation] = [:]
        var places: [DemoPlace] = []
        var placeSubscribers: [UUID: AsyncStream<PlacesSnapshot>.Continuation] = [:]
    }

    /// A place as the fake keeps it; the count stays when the organizer edits the place.
    private struct DemoPlace {
        var id: String
        var draft: PlaceDraft
        var count: Int
        /// Set for the venue file's places: the count then moves slowly around `count` over time.
        var drift: CountDrift?

        func liveCount(at date: Date) -> Int { drift?.count(base: count, at: date) ?? count }
    }

    /// A slow, repeatable swing of a place's count: `count * (1 + swing * sin(2 pi t / period + phase))`.
    /// Derived from the place's id, so every run looks the same and no two places move together.
    private struct CountDrift {
        let swing: Double
        let period: Double
        let phase: Double

        init(id: String, base: Int) {
            let seed = id.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) % 100_003 }
            swing = base >= 10 ? 0.18 : 0.35
            period = Double(150 + seed % 90)
            phase = Double(seed % 628) / 100
        }

        func count(base: Int, at date: Date) -> Int {
            let angle = 2 * Double.pi * date.timeIntervalSinceReferenceDate / period + phase
            return max(0, Int((Double(base) * (1 + swing * sin(angle))).rounded()))
        }
    }

    private static let center = Coordinate(latitude: 44.4268, longitude: 26.1025)
    private static let circleRadiusMeters = 150.0
    private let walkerID = FriendID(rawValue: 0xA1)
    private let staleID = FriendID(rawValue: 0xB2)
    let myID = FriendID(rawValue: 0xC3)
    private let closeID = FriendID(rawValue: 0xD4)
    private let pausedID = FriendID(rawValue: 0xE5)
    private let parkID = FriendID(rawValue: 0xF6)
    private let farID = FriendID(rawValue: 0xC7)
    /// A public square, so screenshots show no one's real place.
    private static let downtownMe = Coordinate(latitude: 44.4355, longitude: 26.1025)
    /// Where the `.venue` scene puts me: on the forecourt, 45 m south-west of the venue's centre.
    private static var venueMe: Coordinate {
        guard let plan = VenueCatalog.plans.first else { return downtownMe }
        return offset(plan.centerCoordinate, meters: 45, bearing: 225)
    }
    /// The point the scene's crowd cells and places are laid out around.
    private static func anchor(for scene: Scene) -> Coordinate { scene == .venue ? venueMe : downtownMe }
    /// How long after `ping` the demo reports a ping coming back, as a friend would.
    private static let pingEchoDelay: Duration = .seconds(4)
    /// The organizer code that unlocks organizer mode in the demo.
    static let organizerCode = "demo"
    /// How long after launch the third announcement arrives.
    static let announcementArrivalDelay: Duration = .seconds(20)
    /// Anonymous phones in the whole demo venue; crowd cells and places count against it.
    private static let venueTotal = 80
    /// How often the venue file's places get a new count.
    private static let placeTick: Duration = .seconds(8)

    /// A well-formed invite with a fixed, meaningless key. The demo never encrypts anything.
    static let demoInvitePayload = "ffk1:AUBBQkNERUZHSElKS0xNTk9QUVJTVFVWV1hZWltcXV5fBERlbW8"
    static let demoInvite: GroupInvite = {
        guard let invite = try? GroupInvite(qrPayload: demoInvitePayload) else {
            preconditionFailure("The built-in demo invite must parse")
        }
        return invite
    }()

    private let hasFriends: Bool
    private let scene: Scene
    /// False plays a phone whose compass gives no heading.
    private let hasHeading: Bool
    /// Ana stands 6 m away instead of 40 m, inside the GPS limit (downtown scene).
    private let friendIsNear: Bool
    /// How a pairing by proximity ends (see `DemoFriendFinder+Pairing.swift`).
    let pairingEnding: PairingRehearsal.Ending
    private let lock = NSLock()
    private var state: State
    /// Meeting point, seeking and precision fakes; see `DemoFriendFinder+Features.swift`.
    let features = DemoFeatures()
    /// My heading: the phone's real compass, or a fixed direction where there is none. It never
    /// turns by itself.
    private let compass = DemoCompass()

    /// - Parameters:
    ///   - name: Initial display name; empty shows the name screen.
    ///   - inGroup: Start already inside a group, running with every permission granted.
    ///   - hasFriends: Whether the canned friends are listed.
    ///   - scene: Which canned friends, and where I am.
    ///   - hasHeading: False plays a phone whose compass gives no heading.
    ///   - friendIsNear: In the downtown scene, Ana stands 6 m away instead of 40 m.
    ///   - announcesAfter: When "the organizer" sends the third announcement; `nil` never.
    ///   - pairingEnding: How "Adaugă prin apropiere" and "Intră prin apropiere" end.
    ///   - preset: Adjusts the initial status last, for example to preview a banner state.
    init(
        name: String = "",
        inGroup: Bool = false,
        hasFriends: Bool = true,
        scene: Scene = .classic,
        hasHeading: Bool = true,
        friendIsNear: Bool = false,
        announcesAfter: Duration? = DemoFriendFinder.announcementArrivalDelay,
        pairingEnding: PairingRehearsal.Ending = .success,
        preset: (inout FriendFinderStatus) -> Void = { _ in }
    ) {
        let scene = VenueDemo.resolved(scene)
        var status = FriendFinderStatus(displayName: name)
        var invite: GroupInvite?
        if inGroup {
            status.group = GroupSummary(tag: GroupTag(rawValue: 0xF00D), myID: myID)
            status.isRunning = true
            status.bluetooth = .ready
            status.location = .whenInUse
            invite = Self.demoInvite
        }
        status.crowdAvailable = true
        status.venueAvailable = true
        status.announcementsAvailable = true
        status.pairingAvailable = true
        preset(&status)
        self.hasFriends = hasFriends
        self.scene = scene
        self.hasHeading = hasHeading
        self.friendIsNear = friendIsNear
        self.pairingEnding = pairingEnding
        let now = Date()
        state = State(
            status: status,
            invite: invite,
            announcements: Self.initialAnnouncements(now: now),
            places: Self.initialPlaces(around: Self.anchor(for: scene), scene: scene)
        )
        if let announcesAfter {
            let arriving = Self.arrivingAnnouncement(now: now)
            Task { [weak self] in
                try? await Task.sleep(for: announcesAfter)
                self?.receive(arriving)
            }
        }
        startSeekDemoIfRequested()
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

    /// The name this phone shows, for the fakes that need it.
    var displayNameNow: String { current { $0.status.displayName } }

    func setDisplayName(_ name: String) {
        update { $0.status.displayName = name }
    }

    // MARK: Streams

    var friends: AsyncStream<[FriendState]> {
        Self.ticking { [self] now in hasFriends ? friendStates(at: now) : [] }
    }

    /// Ten values a second, as a real compass gives while the phone turns, so the arrow and the
    /// rose turn smoothly.
    var me: AsyncStream<SelfState> {
        Self.ticking(every: .milliseconds(100)) { [self] now in selfState(at: now) }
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

    /// A fixed crowd layer around Piața Universității, refreshed every 30 s like the real one.
    var crowd: AsyncStream<CrowdSnapshot> {
        let anchor = Self.anchor(for: scene)
        let hasDrift = current { $0.places.contains { $0.drift != nil } }
        let fromPlaces = scene == .venue && hasDrift
        return AsyncStream { continuation in
            let task = Task { [weak self] in
                while !Task.isCancelled {
                    if fromPlaces, let self {
                        // The hotspots follow the places: the cell of each place holds its phones.
                        continuation.yield(Self.crowdSnapshot(at: Date(), places: self.current { $0.places }))
                        try? await Task.sleep(for: Self.placeTick)
                    } else {
                        continuation.yield(Self.crowdSnapshot(at: Date(), around: anchor))
                        try? await Task.sleep(for: .seconds(30))
                    }
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    var announcements: AsyncStream<[Announcement]> {
        let id = UUID()
        return AsyncStream { continuation in
            lock.lock()
            continuation.yield(Self.valid(state.announcements, at: Date()))
            state.announcementSubscribers[id] = continuation
            lock.unlock()
            continuation.onTermination = { [weak self] _ in
                guard let self else { return }
                self.lock.lock()
                self.state.announcementSubscribers[id] = nil
                self.lock.unlock()
            }
        }
    }

    var places: AsyncStream<PlacesSnapshot> {
        let id = UUID()
        let hasDrift = current { $0.places.contains { $0.drift != nil } }
        return AsyncStream { continuation in
            lock.lock()
            continuation.yield(Self.snapshot(of: state.places))
            state.placeSubscribers[id] = continuation
            lock.unlock()
            // The venue file's places have a count that moves slowly: a new snapshot every few seconds.
            let ticker: Task<Void, Never>? = hasDrift ? Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: Self.placeTick)
                    guard let self, !Task.isCancelled else { return }
                    continuation.yield(Self.snapshot(of: self.current { $0.places }))
                }
            } : nil
            continuation.onTermination = { [weak self] _ in
                ticker?.cancel()
                guard let self else { return }
                self.lock.lock()
                self.state.placeSubscribers[id] = nil
                self.lock.unlock()
            }
        }
    }

    // MARK: Organizer mode

    func unlockOrganizer(code: String) -> Bool {
        guard code == Self.organizerCode else { return false }
        update { $0.status.isOrganizer = true }
        return true
    }

    func lockOrganizer() {
        update { $0.status.isOrganizer = false }
    }

    /// Validates like the contract, then adds the announcement to the list; no event for it.
    func sendAnnouncement(text: String, kind: AnnouncementKind, validMinutes: Int) async throws -> Announcement {
        guard current({ $0.status.isOrganizer }) else { throw AnnouncementError.notOrganizer }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw AnnouncementError.emptyText }
        guard trimmed.utf8.count <= Self.maximumAnnouncementBytes else { throw AnnouncementError.textTooLong }
        guard (1...1440).contains(validMinutes) else { throw AnnouncementError.invalidDuration }
        let issuedAt = Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down))
        let announcement = Announcement(
            id: UInt64.random(in: 1...UInt64.max),
            kind: kind,
            text: trimmed,
            issuedAt: issuedAt,
            expiresAt: issuedAt.addingTimeInterval(TimeInterval(validMinutes) * 60)
        )
        insert(announcement)
        return announcement
    }

    func savePlace(_ draft: PlaceDraft, id: String?) async throws -> String {
        guard current({ $0.status.isOrganizer }) else { throw VenueError.notOrganizer }
        let valid = try draft.validated()
        let placeID = id ?? String(format: "%016llx", UInt64.random(in: 1...UInt64.max))
        changePlaces { places in
            if let index = places.firstIndex(where: { $0.id == placeID }) {
                places[index].draft = valid
            } else {
                places.append(DemoPlace(id: placeID, draft: valid, count: 0, drift: nil))
            }
        }
        return placeID
    }

    func deletePlace(id: String) async throws {
        guard current({ $0.status.isOrganizer }) else { throw VenueError.notOrganizer }
        changePlaces { places in places.removeAll { $0.id == id } }
    }

    /// Plausible totals with an evening rise over the last hour.
    func venueStats() async throws -> VenueStats {
        let (isOrganizer, places, announcements) = current {
            ($0.status.isOrganizer, $0.places.count, Self.valid($0.announcements, at: Date()).count)
        }
        guard isOrganizer else { throw VenueError.notOrganizer }
        let now = Date()
        let minute = Date(timeIntervalSince1970: (now.timeIntervalSince1970 / 60).rounded(.down) * 60)
        let history = (0..<60).map { index -> VenueStats.Sample in
            let minutesAgo = 59 - index
            let rise = Double(index) / 59
            let wobble = sin(Double(index) / 4) * 4
            let tokens = Int((38 + rise * 42 + wobble).rounded())
            return VenueStats.Sample(time: minute.addingTimeInterval(-Double(minutesAgo) * 60), activeTokens: max(0, tokens))
        }
        return VenueStats(
            activeTokens: Self.venueTotal,
            occupiedCells: Self.crowdCounts.count,
            activeGroups: 23,
            storedPackets: 1_412,
            places: places,
            announcements: announcements,
            history: history,
            fetchedAt: now
        )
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

    /// Only remembered in the status: the demo sends nothing.
    func setCrowdSharing(_ on: Bool) {
        update { $0.status.isCrowdSharing = on }
    }

    // MARK: Demo controls

    /// Changes what the status says about the internet, as a real phone losing signal would.
    func setInternetReachable(_ reachable: Bool) {
        update { $0.status.internetReachable = reachable }
    }

    /// "The organizer" sends an announcement of `kind` now: it joins the list and is reported
    /// as received.
    func announceNow(kind: AnnouncementKind) {
        let now = Date().roundedDownToSecond
        let text = kind == .urgent
            ? "Intrarea de sud e închisă din cauza aglomerației. Folosește intrarea de nord, de pe Bulevardul Regina Elisabeta."
            : "Apă gratuită la punctul medical, lângă intrarea de pe Bulevardul Regina Elisabeta."
        receive(Announcement(
            id: UInt64.random(in: 1...UInt64.max), kind: kind, text: text,
            issuedAt: now, expiresAt: now.addingTimeInterval(45 * 60)
        ))
    }

    /// "The organizer" sends `text` of `kind` now, valid 45 minutes, reported as received.
    func announceNow(kind: AnnouncementKind, text: String) {
        let now = Date().roundedDownToSecond
        receive(Announcement(
            id: UInt64.random(in: 1...UInt64.max), kind: kind, text: text,
            issuedAt: now, expiresAt: now.addingTimeInterval(45 * 60)
        ))
    }

    // MARK: Unused in the demo

    func sendSOS() async {}

    // MARK: Canned venue data

    private static let maximumAnnouncementBytes = 304

    private static func initialAnnouncements(now: Date) -> [Announcement] {
        let schedule = Announcement(
            id: 0x5C4E_D01E_0000_0001,
            kind: .scheduleChange,
            text: "Concertul de pe scena principală începe la 22:30, nu la 22:00.",
            issuedAt: now.addingTimeInterval(-25 * 60).roundedDownToSecond,
            expiresAt: now.addingTimeInterval(3 * 60 * 60).roundedDownToSecond
        )
        let weather = Announcement(
            id: 0x5C4E_D01E_0000_0002,
            kind: .weather,
            text: "Ploaie puternică după ora 23:00. Corturile de lângă intrare rămân deschise.",
            issuedAt: now.addingTimeInterval(-10 * 60).roundedDownToSecond,
            expiresAt: now.addingTimeInterval(2 * 60 * 60).roundedDownToSecond
        )
        return [weather, schedule]
    }

    private static func arrivingAnnouncement(now: Date) -> Announcement {
        let issuedAt = now.addingTimeInterval(20).roundedDownToSecond
        return Announcement(
            id: 0x5C4E_D01E_0000_0003,
            kind: .information,
            text: "Apă gratuită la punctul medical, lângă intrarea de pe Bulevardul Regina Elisabeta.",
            issuedAt: issuedAt,
            expiresAt: issuedAt.addingTimeInterval(60 * 60)
        )
    }

    /// The places of the scene: in the venue scene those of the venue file (so they work offline and
    /// are the same on every run); otherwise, or when the file has none, the canned six.
    private static func initialPlaces(around me: Coordinate, scene: Scene) -> [DemoPlace] {
        if scene == .venue, let specs = VenueCatalog.plans.first?.places, !specs.isEmpty {
            var seen = Set<String>()
            return specs.compactMap { spec in
                guard seen.insert(spec.id).inserted else { return nil }
                return DemoPlace(
                    id: spec.id,
                    draft: PlaceDraft(
                        name: spec.name, category: PlaceCategory(rawValue: spec.category) ?? .other,
                        coordinate: spec.coordinate.coordinate, radiusMeters: spec.radius
                    ),
                    count: spec.demoCount,
                    drift: CountDrift(id: spec.id, base: spec.demoCount)
                )
            }
        }
        return initialPlaces(around: me)
    }

    /// Six places within 400 m of Piața Universității, with every crowd level among them.
    private static func initialPlaces(around me: Coordinate) -> [DemoPlace] {
        func place(_ id: String, _ name: String, _ category: PlaceCategory, meters: Double, bearing: Double, radius: Int, count: Int) -> DemoPlace {
            DemoPlace(
                id: id,
                draft: PlaceDraft(name: name, category: category, coordinate: offset(me, meters: meters, bearing: bearing), radiusMeters: radius),
                count: count,
                drift: nil
            )
        }
        return [
            place("a000000000000001", "Scena principală", .stage, meters: 220, bearing: 20, radius: 60, count: 22),
            place("a000000000000002", "Bar Universitate", .bar, meters: 120, bearing: 110, radius: 25, count: 12),
            place("a000000000000003", "Food court", .restaurant, meters: 300, bearing: 200, radius: 40, count: 6),
            place("a000000000000004", "Intrarea de nord", .entrance, meters: 380, bearing: 340, radius: 30, count: 4),
            place("a000000000000005", "Toalete", .toilets, meters: 160, bearing: 260, radius: 15, count: 2),
            place("a000000000000006", "Punct medical", .medical, meters: 250, bearing: 150, radius: 20, count: 0),
        ]
    }

    private static func snapshot(of places: [DemoPlace], at now: Date = Date()) -> PlacesSnapshot {
        PlacesSnapshot(
            places: places.map { place in
                Place(
                    id: place.id, name: place.draft.name, category: place.draft.category,
                    coordinate: place.draft.coordinate, radiusMeters: place.draft.radiusMeters,
                    count: place.liveCount(at: now), total: venueTotal
                )
            },
            total: venueTotal,
            updatedAt: now
        )
    }

    /// The crowd layer of the venue scene: each place's phones in the cell that holds the place.
    private static func crowdSnapshot(at now: Date, places: [DemoPlace]) -> CrowdSnapshot {
        var counts: [CrowdCell: Int] = [:]
        for place in places {
            let count = place.liveCount(at: now)
            if count > 0 { counts[CrowdCell.containing(place.draft.coordinate), default: 0] += count }
        }
        let cells = counts.map { CrowdCellState(cell: $0.key, count: $0.value, total: venueTotal) }
        return CrowdSnapshot(cells: cells, total: venueTotal, updatedAt: now)
    }

    /// Fifteen cells, all four levels against a total of 80: offsets (rows, columns) from the
    /// cell of Piața Universității, and counts.
    private static let crowdCounts: [(row: Int, col: Int, count: Int)] = [
        (4, 1, 22), (4, 2, 12), (-1, 2, 10), (3, 1, 6), (-5, -2, 5), (-3, 3, 5), (7, -2, 4),
        (0, 0, 3), (1, -3, 2), (-2, -1, 2), (2, 3, 2), (5, 0, 1), (-4, 1, 1), (6, -3, 1), (0, 4, 1),
    ]

    private static func crowdSnapshot(at now: Date, around anchor: Coordinate) -> CrowdSnapshot {
        let origin = CrowdCell.containing(anchor)
        let cells = crowdCounts.map { entry in
            CrowdCellState(cell: CrowdCell(row: origin.row + entry.row, col: origin.col + entry.col), count: entry.count, total: venueTotal)
        }
        return CrowdSnapshot(cells: cells, total: venueTotal, updatedAt: now)
    }

    private static func valid(_ announcements: [Announcement], at date: Date) -> [Announcement] {
        announcements.filter { $0.isValid(at: date) }
    }

    /// Adds an announcement from "the organizer" and reports it as received.
    private func receive(_ announcement: Announcement) {
        insert(announcement)
        emit(.announcementReceived(announcement))
    }

    private func insert(_ announcement: Announcement) {
        lock.lock()
        state.announcements.removeAll { $0.id == announcement.id }
        // Newest first; on a tie the later one goes first.
        let index = state.announcements.firstIndex { $0.issuedAt <= announcement.issuedAt } ?? state.announcements.endIndex
        state.announcements.insert(announcement, at: index)
        let list = Self.valid(state.announcements, at: Date())
        let subscribers = Array(state.announcementSubscribers.values)
        lock.unlock()
        for subscriber in subscribers { subscriber.yield(list) }
    }

    @discardableResult
    private func changePlaces(_ change: (inout [DemoPlace]) -> Void) -> [DemoPlace] {
        lock.lock()
        change(&state.places)
        let places = state.places
        let subscribers = Array(state.placeSubscribers.values)
        lock.unlock()
        let snapshot = Self.snapshot(of: places)
        for subscriber in subscribers { subscriber.yield(snapshot) }
        return places
    }

    // MARK: Canned data

    private func selfState(at now: Date) -> SelfState {
        // The heading is the phone's own (see `DemoCompass`); nothing here turns by itself.
        if scene == .venue {
            let heading = compass.reading()
            return SelfState(
                coordinate: Self.venueMe, accuracyMeters: 5, headingDegrees: heading.degrees, updatedAt: now,
                headingAccuracyDegrees: heading.accuracy
            )
        }
        let heading = hasHeading ? compass.reading() : nil
        if scene == .downtown {
            return SelfState(
                coordinate: Self.downtownMe, accuracyMeters: 5, headingDegrees: heading?.degrees, updatedAt: now,
                headingAccuracyDegrees: heading?.accuracy
            )
        }
        return SelfState(
            coordinate: Coordinate(latitude: Self.center.latitude + 0.0006, longitude: Self.center.longitude - 0.0004),
            accuracyMeters: 5,
            headingDegrees: heading?.degrees,
            updatedAt: now,
            headingAccuracyDegrees: heading?.accuracy
        )
    }

    func friendStates(at now: Date) -> [FriendState] {
        if scene == .venue { return venueFriends(at: now) }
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
                battery: 60, accuracyMeters: 6, isPaused: false,
                // Vlad is heard directly and the signal says he is next to me: a band, as on a phone.
                proximity: FriendProximity(
                    band: .touching, estimatedMeters: 0.8, lowerMeters: 0.4, upperMeters: 1.5, updatedAt: now.addingTimeInterval(-1)
                ),
                isHeardDirectly: true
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
                id: walkerID, name: "Ana", coordinate: Self.offset(me, meters: friendIsNear ? 6 : 40, bearing: walkBearing),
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

    /// Friends placed by the venue's own plan, so the screenshots show the feature: one in each hall
    /// (with a good, a fair and a poor fix, so each wording of the "at the venue" line appears), one
    /// at the car park, one about 200 m away, one paused. Fixed positions, so every run looks the same.
    private func venueFriends(at now: Date) -> [FriendState] {
        guard let plan = VenueCatalog.plans.first else { return downtownFriends(at: now) }
        func inHall(_ index: Int, east: Double, north: Double) -> Coordinate {
            guard plan.zones.indices.contains(index) else { return plan.centerCoordinate }
            return Self.offset(plan.zones[index].label.coordinate, east: east, north: north)
        }
        let carPark = plan.points.first { $0.kind == .parking }?.coordinate.coordinate
            ?? Self.offset(plan.centerCoordinate, meters: 70, bearing: 270)
        return [
            FriendState(
                id: walkerID, name: "Ana", coordinate: inHall(0, east: 4, north: -7),
                updatedAt: now.addingTimeInterval(-4), source: .bluetooth,
                battery: 80, accuracyMeters: 8, isPaused: false
            ),
            FriendState(
                id: parkID, name: "Ioana", coordinate: inHall(1, east: -3, north: 4),
                updatedAt: now.addingTimeInterval(-20), source: .internet,
                battery: 64, accuracyMeters: 20, isPaused: false
            ),
            FriendState(
                id: staleID, name: "Radu", coordinate: inHall(2, east: 4, north: -6),
                updatedAt: now.addingTimeInterval(-40), source: .bridge,
                battery: 35, accuracyMeters: 40, isPaused: false
            ),
            FriendState(
                id: closeID, name: "Vlad", coordinate: Self.offset(carPark, meters: 6, bearing: 150),
                updatedAt: now.addingTimeInterval(-8), source: .bluetooth,
                battery: 55, accuracyMeters: 6, isPaused: false
            ),
            FriendState(
                id: farID, name: "Cristi", coordinate: Self.offset(plan.centerCoordinate, meters: 200, bearing: 100),
                updatedAt: now.addingTimeInterval(-30), source: .internet,
                battery: 12, accuracyMeters: 10, isPaused: false
            ),
            FriendState(
                id: pausedID, name: "Maria", coordinate: nil,
                updatedAt: nil, source: .bluetooth,
                battery: nil, accuracyMeters: nil, isPaused: true
            ),
        ]
    }

    /// The point `east` and `north` metres from `origin`.
    private static func offset(_ origin: Coordinate, east: Double, north: Double) -> Coordinate {
        let metersPerDegree = 111_320.0
        return Coordinate(
            latitude: origin.latitude + north / metersPerDegree,
            longitude: origin.longitude + east / (metersPerDegree * cos(origin.latitude * .pi / 180))
        )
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

    /// A new stream per access: yields the current value now, then every `interval`.
    private static func ticking<Value: Sendable>(
        every interval: Duration = .seconds(1),
        _ make: @escaping @Sendable (Date) -> Value
    ) -> AsyncStream<Value> {
        AsyncStream { continuation in
            let task = Task {
                while !Task.isCancelled {
                    continuation.yield(make(Date()))
                    try? await Task.sleep(for: interval)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    func emit(_ event: FriendFinderEvent) {
        lock.lock()
        let subscribers = Array(state.eventSubscribers.values)
        lock.unlock()
        for subscriber in subscribers { subscriber.yield(event) }
    }

    /// Whether organizer mode is on, for the Drop Sync stand-in in another file.
    var isOrganizerNow: Bool { current { $0.status.isOrganizer } }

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

private extension Date {
    var roundedDownToSecond: Date {
        Date(timeIntervalSince1970: timeIntervalSince1970.rounded(.down))
    }
}
