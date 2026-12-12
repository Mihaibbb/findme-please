import Foundation

/// The `FriendFinder` implementation: group state, location, packet sealing and the mesh.
///
/// Concurrency: one private serial queue owns every mutable property. Public synchronous
/// methods enter it with `queue.sync`; callbacks from the mesh, the internet courier,
/// location and environment hop onto it with `queue.async`. Code on the queue may call
/// `MeshRelay`, `InternetCourier`, the link layer and the location source synchronously:
/// none of them ever waits on this queue, and every handler this engine registers only
/// hops with `async`.
///
/// Transports: every frame the engine builds goes to Bluetooth. When the dependencies carry
/// an `InternetTransport`, an `InternetCourier` also publishes this phone's frames (every
/// profile and ping; a position when `InternetPositionCadence` says so), uploads every frame
/// the mesh hears as a bridge, and fetches the group's frames. Outgoing frames go through
/// `broadcast(_:toInternet:)`; incoming ones, whatever carried them, through
/// `ingest(_:source:at:)`. A frame fetched from the internet is never sent over Bluetooth
/// and never offered to the bridge (docs/DECISIONS.md 15: the bridge goes one way).
///
/// Pings ("come to me"): `ping(_:)` sends three copies 1.5 s apart, each a fresh frame,
/// over Bluetooth and the internet. A ping addressed to this phone emits
/// `FriendFinderEvent.pingReceived` at most once per sender per 10 s, so the copies
/// collapse into one event; a ping addressed to someone else is ignored here (the mesh still
/// relays it). Neither sharing nor a pause is checked on either side.
///
/// Sending: one function, `sendPositionIfDue(_:)`, decides whether a position is due (the
/// last one went out at least one interval ago). The repeating timer calls it, and so do
/// every location fix and every accepted group frame: when iOS throttles or suspends the
/// process the timer runs late, and those wakes still drive a send. They never make
/// positions go out more often than the interval.
///
/// Crowd density: with a `CrowdService` the engine owns
/// a `CrowdReporter`, started and stopped with the engine and fed every location fix (nil when
/// location is denied or restricted or the fix is older than `maxFixAge`). It reports only
/// while the user's crowd consent is on and location is permitted; it fetches counts either
/// way, and its snapshots go to `crowd`. Crowd reporting needs no group and is independent of
/// `setSharing`. Separately, `MeshRelay` counts the distinct sender sessions heard in the last
/// 60 s; the engine copies that count into `status.nearbyPhoneCount` on each tick.
///
/// Storage: when the store cannot be read (`GroupStoreLoad.unavailable`, for example before
/// the first unlock after a boot) the engine comes up with no group and saves nothing,
/// so it cannot overwrite the real state. It loads again on `start()`, on every tick while
/// running, when protected data becomes available and when the app becomes active; once a
/// load succeeds it resumes as `init` would have.
final class FriendFinderEngine: FriendFinder, @unchecked Sendable {
    // @unchecked: mutable state is confined to `queue`; the rest is immutable or thread-safe.

    struct Dependencies {
        var link: LinkLayer
        var location: LocationSource
        var store: GroupStore
        var environment: AppEnvironment
        var clock: WallClock
        /// Drives the send tick; also handed to `MeshRelay` for relay jitter.
        var scheduler: MeshScheduler
        /// Where packets travel when there is signal; nil means Bluetooth only.
        var internet: (any InternetTransport)?
        /// Where crowd reports go and counts come from; nil means no crowd counts.
        var crowd: (any CrowdService)? = nil
        var crowdConfig: CrowdConfig = .standard
        /// Places, backend announcements and organizer statistics; nil means none.
        var venue: (any VenueService)? = nil
    }

    /// Group-level fate of the frames handed to `ingest`. For tests and diagnostics.
    struct GroupCounters: Equatable, Sendable {
        /// Applied to the friend table.
        var accepted = 0
        /// Another group's tag, or this phone is in no group. Still relayed by the mesh.
        var otherGroup = 0
        /// Our tag, but the sealed box did not open.
        var decryptFailures = 0
        /// Opened, but the plaintext did not decode.
        var malformed = 0
        /// WIRE_FORMAT §6 rule 6.
        var replayed = 0
        /// WIRE_FORMAT §6 rule 5.
        var fromTheFuture = 0
        /// WIRE_FORMAT §6 rule 7: from the internet and older than 600 s.
        var tooOld = 0
        /// Carried this phone's own member ID.
        var ownPackets = 0
        /// A copy of a member's newest packet over a better transport: only the source changed.
        var sourceUpgrades = 0
        /// Pings addressed to another member: decrypted, then ignored.
        var pingsForOthers = 0
        /// `pingReceived` events emitted.
        var pingEvents = 0
    }

    /// What asked for a position send.
    enum SendTrigger: Sendable, Equatable {
        /// The repeating timer.
        case timer
        /// A new location fix.
        case locationFix
        /// A group frame was accepted (a neighbour's traffic woke the process).
        case groupFrame
    }

    /// A fix older than this is not sent: positions carry "no fix" instead.
    static let maxFixAge: TimeInterval = 60
    /// Lower bounds applied to the configuration's intervals.
    static let minimumBluetoothSendInterval: TimeInterval = 0.5
    static let minimumInternetInterval: TimeInterval = 1
    /// WIRE_FORMAT §6 rule 7: a frame from the internet older than this is ignored.
    static let maxInternetPacketAge: TimeInterval = 600
    /// A ping goes out this many times, each copy a fresh frame, this far apart.
    static let pingCopies = 3
    static let pingCopyInterval: TimeInterval = 1.5
    /// At most one `pingReceived` event per sender per this many seconds.
    static let pingEventInterval: TimeInterval = 10
    /// Senders remembered for `pingEventInterval`; beyond this, the oldest are forgotten.
    private static let pingSendersTracked = 64
    /// A repeated crowd failure line is logged at most this often.
    private static let crowdFailureLogInterval: TimeInterval = 300
    /// The timer may send this fraction of an interval early: it runs on the uptime clock
    /// while sends are timed on the wall clock, and the two drift apart slightly.
    private static let timerSlackFraction = 0.1

    private struct GroupContext {
        let key: GroupKey
        let cipher: GroupCipher
        let memberID: FriendID
    }

    private static let logCapacity = 200
    private static let decryptFailureLogInterval: TimeInterval = 60
    private static let timestampStyle = Date.ISO8601FormatStyle(includingFractionalSeconds: true)

    /// The configuration in use: the one given at init with its intervals clamped
    /// (`effectiveConfiguration`). The internet transport reads its intervals here.
    let configuration: FriendFinderConfiguration
    private let link: LinkLayer
    private let location: LocationSource
    private let store: GroupStore
    private let environment: AppEnvironment
    private let clock: WallClock
    /// Times the ping copies.
    private let scheduler: MeshScheduler
    /// Present when the dependencies carry an `InternetTransport`.
    private let courier: InternetCourier?
    /// Present when the dependencies carry a `CrowdService`.
    private let crowdReporter: CrowdReporter?
    private let mesh: MeshRelay
    private let tickTimer: RepeatingTick
    private let queue = DispatchQueue(label: "app.findme.FriendFinderKit.engine")

    private let friendsOut: Broadcaster<[FriendState]>
    private let meOut: Broadcaster<SelfState>
    private let eventsOut: Broadcaster<FriendFinderEvent>
    private let statusOut: Broadcaster<FriendFinderStatus>
    private let diagnosticsOut: Broadcaster<Diagnostics>
    private let crowdOut: Broadcaster<CrowdSnapshot>
    // Stub: implemented in the engine wiring commit.
    private let announcementsOut: Broadcaster<[Announcement]>
    // Stub: implemented in the engine wiring commit.
    private let placesOut: Broadcaster<PlacesSnapshot>
    /// The venue service from the dependencies; nil means no places or statistics.
    private let venue: (any VenueService)?

    // MARK: Queue-confined state

    private var persisted: PersistedState
    private var group: GroupContext?
    private var friendTable: FriendTable
    /// False after a load reported the store unavailable, until a later load succeeds.
    /// While false, `save()` does nothing.
    private var storeReadable: Bool
    private var isRunning = false
    /// Bumped on every start and stop, so a tick from an earlier run does nothing.
    private var runGeneration: UInt64 = 0
    /// Positions broadcast in this run; every Nth one carries a profile too.
    private var positionSends = 0
    /// When the last position was broadcast, or when the run started (wall clock).
    private var lastPositionSendAt: Date?
    private var bluetooth: BluetoothStatus
    private var locationPermission: LocationPermission
    private var readyLinks: [LinkID: SessionID] = [:]
    private var selfState: SelfState
    private var diagnosticsValue = Diagnostics()
    private var recentLog: [String] = []
    private var groupCounters = GroupCounters()
    private var lastBluetoothFrameAt: Date?
    private var unreportedDecryptFailures = 0
    private var lastDecryptFailureReport: Date?
    private var internetCadence: InternetPositionCadence
    /// The courier's reachability as last logged.
    private var loggedReachability = InternetReachability.unknown
    /// The ping copies still to send, by an ID of their own.
    private var pendingPingCopies: [UInt64: MeshScheduledWork] = [:]
    private var nextPingCopyID: UInt64 = 0
    /// When the last `pingReceived` event was emitted, per sender (this phone's clock).
    private var lastPingEventAt: [FriendID: Date] = [:]
    /// `MeshRelay.recentSenderCount()` as of the last tick.
    private var nearbyPhoneCount = 0
    /// Whether the crowd reporter was last given a fix (rather than nil).
    private var crowdHasFix = false
    /// When each crowd failure line was last logged. The lines come from a small fixed set
    /// (kind and error type); the table is cleared if it ever grows past a few entries.
    private var crowdFailureLoggedAt: [String: Date] = [:]
    /// While stopped with a timed share or pause: the job that flips it on time.
    private var sharingFlipWork: MeshScheduledWork?
    private var sharingFlipGeneration: UInt64 = 0

    // MARK: - Init

    /// Builds the engine. When the stored state says the engine was running and there is a
    /// group, the mesh, location and the tick start before this returns, without asking for
    /// any permission (state restoration after a relaunch by iOS).
    ///
    /// When the store is unavailable the engine comes up with no group and does not save
    /// until a later load succeeds (see the type's documentation).
    init(configuration: FriendFinderConfiguration, dependencies: Dependencies) {
        let effective = Self.effectiveConfiguration(configuration)
        self.configuration = effective
        self.link = dependencies.link
        self.location = dependencies.location
        self.store = dependencies.store
        self.environment = dependencies.environment
        self.clock = dependencies.clock
        self.scheduler = dependencies.scheduler
        self.courier = dependencies.internet.map { transport in
            InternetCourier(
                transport: transport,
                clock: dependencies.clock,
                scheduler: dependencies.scheduler,
                config: InternetCourierConfig(effective)
            )
        }
        self.crowdReporter = dependencies.crowd.map { service in
            CrowdReporter(
                service: service,
                clock: dependencies.clock,
                scheduler: dependencies.scheduler,
                config: dependencies.crowdConfig
            )
        }
        self.internetCadence = InternetPositionCadence(
            interval: effective.internetSendInterval,
            moveThresholdMeters: effective.internetMoveThresholdMeters
        )
        self.mesh = MeshRelay(link: dependencies.link, clock: dependencies.clock, scheduler: dependencies.scheduler)
        self.tickTimer = RepeatingTick(scheduler: dependencies.scheduler)

        let loaded = dependencies.store.load()
        let stored: PersistedState
        if case .found(let state) = loaded {
            stored = state
        } else {
            stored = PersistedState()
        }
        let restored = Self.restore(stored, nowMillis: Self.millis(dependencies.clock.now()))
        let table = restored.table
        let initialSelf = Self.selfState(fix: dependencies.location.lastFix, heading: nil)
        self.storeReadable = loaded != .unavailable
        self.persisted = restored.state
        self.group = restored.group
        self.friendTable = table
        self.bluetooth = Self.bluetoothStatus(dependencies.link.availability)
        self.locationPermission = Self.permission(dependencies.location.authorization)
        self.selfState = initialSelf

        self.friendsOut = Broadcaster(initial: table.states, replaysLatest: true, bufferSize: 1)
        self.meOut = Broadcaster(initial: initialSelf, replaysLatest: true, bufferSize: 1)
        self.eventsOut = Broadcaster(initial: nil, replaysLatest: false, bufferSize: 16)
        self.statusOut = Broadcaster(initial: FriendFinderStatus(), replaysLatest: true, bufferSize: 1)
        self.diagnosticsOut = Broadcaster(initial: Diagnostics(), replaysLatest: true, bufferSize: 1)
        self.crowdOut = Broadcaster(initial: CrowdSnapshot.empty, replaysLatest: true, bufferSize: 1)
        // Stub: implemented in the engine wiring commit.
        self.announcementsOut = Broadcaster(initial: [], replaysLatest: true, bufferSize: 1)
        // Stub: implemented in the engine wiring commit.
        self.placesOut = Broadcaster(initial: PlacesSnapshot.empty, replaysLatest: true, bufferSize: 1)
        self.venue = dependencies.venue

        mesh.setFrameHandler { [weak self] received in
            self?.hop { $0.handleMeshFrame(received) }
        }
        mesh.setNeighbourHandler { [weak self] change in
            self?.hop { $0.handleNeighbourChange(change) }
        }
        mesh.setAvailabilityHandler { [weak self] availability in
            self?.hop { $0.handleAvailability(availability) }
        }
        location.setEventHandler { [weak self] event in
            self?.hop { $0.handleLocationEvent(event) }
        }
        environment.addLifecycleObserver { [weak self] event in
            self?.hop { $0.handleLifecycle(event) }
        }
        environment.addProtectedDataObserver { [weak self] in
            self?.hop { $0.reloadStoreIfUnavailable(trigger: "protected data became available") }
        }
        courier?.setPacketHandler { [weak self] frame, source, receivedAt in
            self?.hop { $0.handleInternetFrame(frame, source: source, at: receivedAt) }
        }
        courier?.setStatusHandler { [weak self] _ in
            self?.hop { $0.handleInternetStatusChange() }
        }
        crowdReporter?.setSnapshotHandler { [weak self] snapshot in
            self?.hop { $0.crowdOut.update(snapshot) }
        }
        crowdReporter?.setFailureHandler { [weak self] line in
            self?.hop { $0.noteCrowdFailure(line) }
        }

        queue.sync {
            if !storeReadable {
                appendLog("stored state unavailable: no group and no saving until it can be read")
            }
            courier?.setGroup(group?.cipher.tag)
            applyCrowdSharing()
            if persisted.wasRunning, group != nil {
                startTransports(logText: "restarted after relaunch")
            } else {
                armSharingFlipJob()
            }
            publishStatus()
            refreshDiagnostics()
        }
    }

    deinit {
        // No other reference exists, so the confined state is safe to read here.
        tickTimer.cancel()
        sharingFlipWork?.cancel()
        for work in pendingPingCopies.values { work.cancel() }
        if isRunning {
            mesh.stop()
            location.stop()
            courier?.stop()
            crowdReporter?.stop()
        }
        friendsOut.finish()
        meOut.finish()
        eventsOut.finish()
        statusOut.finish()
        diagnosticsOut.finish()
        crowdOut.finish()
    }

    // MARK: - FriendFinder

    /// Asks for location permission (without waiting for the answer), then starts location,
    /// the mesh and the send tick. Starting with no group is allowed: the phone only relays.
    /// When already running it only checks the permissions again, reports them through
    /// `status` and returns without throwing. Loads the store again first if it was unavailable.
    /// - Throws: when not running, `.locationUnauthorized` when location is already denied
    ///   or restricted, `.bluetoothUnauthorized` when the link layer already reports
    ///   `.unauthorized` (the real one knows only after the first prompt was answered).
    func start() async throws {
        try queue.sync { try startOnQueue() }
    }

    func stop() {
        queue.sync { stopOnQueue() }
    }

    func createGroup() -> GroupInvite {
        queue.sync {
            let key = GroupKey.generate()
            adopt(key: key, inviterName: persisted.displayName, logText: "group created")
            return GroupInvite(key: key, inviterName: persisted.displayName)
        }
    }

    /// Joins the invite's group. An invite for the group this phone is already in (the same
    /// QR code scanned again) changes nothing: the member ID and the friends are kept.
    func join(_ invite: GroupInvite) throws {
        guard let key = invite.key else { throw FriendFinderError.invalidInvite }
        queue.sync {
            if let group, group.key == key {
                appendLog("invite for the current group: member ID and friends kept")
                return
            }
            adopt(key: key, inviterName: invite.inviterName, logText: "group joined")
        }
    }

    /// Leaves the group. Nothing goes out: there is no group left to send for.
    func leaveGroup() {
        queue.sync {
            guard group != nil else { return }
            group = nil
            friendTable = FriendTable()
            persisted.group = nil
            persisted.knownFriends = []
            save()
            groupDidChange()
            appendLog("group left")
            publishFriends()
            publishStatus()
        }
    }

    /// The current group's invite, carrying this phone's display name: whoever scans it
    /// joins from this phone.
    func currentInvite() -> GroupInvite? {
        queue.sync {
            group.map { GroupInvite(key: $0.key, inviterName: persisted.displayName) }
        }
    }

    /// Stores the name and, when running in a group, sends a profile at once (the regular
    /// profile cadence would carry it too, within `profileEveryNthPosition` ticks).
    func setDisplayName(_ name: String) {
        queue.sync {
            guard persisted.displayName != name else { return }
            persisted.displayName = name
            save()
            appendLog("display name changed")
            if isRunning, let profile = profilePacket(), let frame = seal(profile) {
                broadcast(frame, toInternet: true)
            }
            publishStatus()
        }
    }

    var friends: AsyncStream<[FriendState]> { friendsOut.stream() }

    var me: AsyncStream<SelfState> { meOut.stream() }

    /// Emits `pingReceived` for pings addressed to this phone (see the type's documentation).
    var events: AsyncStream<FriendFinderEvent> { eventsOut.stream() }

    var status: AsyncStream<FriendFinderStatus> { statusOut.stream() }

    var diagnostics: AsyncStream<Diagnostics> { diagnosticsOut.stream() }

    /// `CrowdSnapshot.empty` until the reporter's first fetch, and again after `stop()`.
    var crowd: AsyncStream<CrowdSnapshot> { crowdOut.stream() }

    /// Stores the consent and applies it to the reporter (see the type's documentation).
    func setCrowdSharing(_ on: Bool) {
        queue.sync {
            guard persisted.crowdSharing != on else { return }
            persisted.crowdSharing = on
            save()
            appendLog(on ? "crowd sharing on" : "crowd sharing off")
            applyCrowdSharing()
            publishStatus()
            refreshDiagnostics()
        }
    }

    /// Sends a ping to `friend`: three copies 1.5 s apart, each a fresh frame, over
    /// Bluetooth and, with a courier, the internet. Returns once the first copy is handed
    /// over. Does nothing when not running, in no group, or for this phone's own ID. The
    /// later copies are dropped when the engine stops or the group changes first.
    func ping(_ friend: FriendID) async {
        queue.sync { pingOnQueue(friend) }
    }

    /// `setSharing(false, until: t)` pauses: positions go out marked paused, with no
    /// coordinate, and sharing resumes once the clock passes `t`. `setSharing(true, until: t)`
    /// shares and pauses once the clock passes `t`. `nil`: until changed. The flip is checked
    /// whenever a position is built and on every tick, and is persisted. When running in a
    /// group, a position goes out at once.
    func setSharing(_ on: Bool, until: Date?) {
        queue.sync {
            persisted.isSharing = on
            persisted.sharingFlipsAt = until
            armSharingFlipJob()
            switch (on, until) {
            case (true, nil): appendLog("sharing resumed")
            case (true, _): appendLog("sharing resumed with an end time")
            case (false, nil): appendLog("sharing paused")
            case (false, _): appendLog("sharing paused with a resume time")
            }
            save()
            if isRunning, group != nil {
                sendPosition(trigger: nil, withProfile: false)
            }
            publishStatus()
        }
    }

    // MARK: Announcements, places and organizer mode

    // Stub: implemented in the engine wiring commit.
    var announcements: AsyncStream<[Announcement]> { announcementsOut.stream() }

    // Stub: implemented in the engine wiring commit.
    var places: AsyncStream<PlacesSnapshot> { placesOut.stream() }

    // Stub: implemented in the engine wiring commit.
    func unlockOrganizer(code: String) -> Bool { false }

    // Stub: implemented in the engine wiring commit.
    func lockOrganizer() {}

    // Stub: implemented in the engine wiring commit.
    func sendAnnouncement(text: String, kind: AnnouncementKind, validMinutes: Int) async throws -> Announcement {
        throw AnnouncementError.notOrganizer
    }

    // Stub: implemented in the engine wiring commit.
    func savePlace(_ draft: PlaceDraft, id: String?) async throws -> String {
        throw VenueError.unavailable
    }

    // Stub: implemented in the engine wiring commit.
    func deletePlace(id: String) async throws {
        throw VenueError.unavailable
    }

    // Stub: implemented in the engine wiring commit.
    func venueStats() async throws -> VenueStats {
        throw VenueError.unavailable
    }

    /// Does nothing: meeting points are out of scope for the demo.
    func setMeetingPoint(_ point: Coordinate) {}

    /// Does nothing: SOS is out of scope for the demo.
    func sendSOS() async {}

    // MARK: - Synchronous snapshots (tests)

    func currentFriends() -> [FriendState] {
        queue.sync { friendTable.states }
    }

    func currentStatus() -> FriendFinderStatus {
        queue.sync { makeStatus() }
    }

    func currentSelf() -> SelfState {
        queue.sync { selfState }
    }

    func currentDiagnostics() -> Diagnostics {
        queue.sync { diagnosticsValue }
    }

    func currentGroupCounters() -> GroupCounters {
        queue.sync { groupCounters }
    }

    /// The mesh session ID this engine sends with.
    var sessionID: SessionID { mesh.sessionID }

    /// Returns once the mesh and this engine have handled everything already queued.
    /// Must not be called from the engine's queue.
    func waitUntilIdle() {
        mesh.waitUntilIdle()
        queue.sync {}
    }

    /// Runs `ingest` with the current time, as if the frame had arrived over Bluetooth.
    func ingestForTesting(_ frame: MeshFrame, source: Source = .bluetooth) {
        queue.sync { ingest(frame, source: source, at: clock.now()) }
    }

    /// The internet courier's status; nil when there is no internet transport.
    func currentInternetStatus() -> InternetCourierStatus? {
        courier?.status()
    }

    /// Returns once the internet courier has no transport call running. Tests only.
    func waitUntilInternetIdle() async {
        await courier?.waitUntilIdle()
    }

    /// Returns once the crowd reporter has no service call running. Tests only.
    func waitUntilCrowdIdle() async {
        await crowdReporter?.waitUntilIdle()
    }

    /// The crowd reporter's counters; nil without a crowd service. Tests only.
    func currentCrowdCounters() -> CrowdReporterCounters? {
        crowdReporter?.counters()
    }

    // MARK: - Start and stop (queue)

    private func startOnQueue() throws {
        reloadStoreIfUnavailable(trigger: "start")
        location.requestAuthorization()
        let authorization = location.authorization
        updateLocationPermission(Self.permission(authorization))
        let availability = link.availability
        updateBluetooth(Self.bluetoothStatus(availability))
        if isRunning {
            // Idempotent: the permissions were checked again above; status reports them.
            if !persisted.wasRunning {
                persisted.wasRunning = true
                save()
            }
            appendLog("start while running: permissions checked again")
            publishStatus()
            refreshDiagnostics()
            return
        }
        if authorization == .denied || authorization == .restricted {
            appendLog("start refused: location not authorized")
            publishStatus()
            throw FriendFinderError.locationUnauthorized
        }
        if availability == .unauthorized {
            appendLog("start refused: bluetooth not authorized")
            publishStatus()
            throw FriendFinderError.bluetoothUnauthorized
        }
        if !persisted.wasRunning {
            persisted.wasRunning = true
            save()
        }
        startTransports(logText: "started")
    }

    private func startTransports(logText: String) {
        guard !isRunning else { return }
        isRunning = true
        runGeneration &+= 1
        positionSends = 0
        // The start counts as a send: the first position goes out one interval later (the
        // `.ready` catch-up covers new neighbours before that).
        lastPositionSendAt = clock.now()
        internetCadence.reset()
        sharingFlipWork?.cancel()
        sharingFlipWork = nil
        location.start()
        mesh.start()
        courier?.start()
        applyCrowdSharing()
        feedCrowdFix()
        crowdReporter?.start()
        updateBluetooth(Self.bluetoothStatus(link.availability))
        restartTimer()
        appendLog(logText)
        applySharingFlipIfDue()
        publishStatus()
        refreshDiagnostics()
    }

    /// (Re)starts the send timer: it fires one interval from now, then every interval.
    private func restartTimer() {
        let generation = runGeneration
        tickTimer.start(interval: configuration.bluetoothSendInterval) { [weak self] in
            self?.hop { $0.tick(generation: generation) }
        }
    }

    private func stopOnQueue() {
        if persisted.wasRunning {
            persisted.wasRunning = false
            save()
        }
        guard isRunning else {
            publishStatus()
            return
        }
        isRunning = false
        runGeneration &+= 1
        tickTimer.cancel()
        cancelPendingPingCopies()
        mesh.stop()
        location.stop()
        courier?.stop()
        crowdReporter?.stop()
        readyLinks.removeAll()
        nearbyPhoneCount = 0
        armSharingFlipJob()
        appendLog("stopped")
        publishStatus()
        refreshDiagnostics()
    }

    private func adopt(key: GroupKey, inviterName: String, logText: String) {
        let memberID = FriendID.random()
        group = GroupContext(key: key, cipher: GroupCipher(key: key), memberID: memberID)
        friendTable = FriendTable()
        persisted.group = PersistedState.Group(key: key.rawValue, memberID: memberID.rawValue, inviterName: inviterName)
        persisted.knownFriends = []
        save()
        groupDidChange()
        appendLog(logText)
        publishFriends()
        publishStatus()
        if isRunning {
            // Neighbours already linked get no new catch-up: tell them about the new member now.
            sendPosition(trigger: nil, withProfile: true)
        }
    }

    /// Tells the courier about the new group (or none) and forgets per-group state.
    private func groupDidChange() {
        courier?.setGroup(group?.cipher.tag)
        internetCadence.reset()
        cancelPendingPingCopies()
        lastPingEventAt.removeAll()
    }

    // MARK: - Pings (queue)

    private func pingOnQueue(_ friend: FriendID) {
        guard isRunning, let group, friend != group.memberID else { return }
        guard sendPing(to: friend) else { return }
        appendLog("ping sent")
        let generation = runGeneration
        let memberID = group.memberID
        for copy in 1..<Self.pingCopies {
            nextPingCopyID &+= 1
            let id = nextPingCopyID
            pendingPingCopies[id] = scheduler.schedule(after: Double(copy) * Self.pingCopyInterval) { [weak self] in
                self?.hop { $0.sendPingCopy(id: id, to: friend, generation: generation, memberID: memberID) }
            }
        }
    }

    /// A later copy: sent only while the run and the group it was asked in still hold.
    private func sendPingCopy(id: UInt64, to friend: FriendID, generation: UInt64, memberID: FriendID) {
        guard pendingPingCopies.removeValue(forKey: id) != nil else { return }
        guard isRunning, generation == runGeneration, group?.memberID == memberID else { return }
        sendPing(to: friend)
    }

    /// Seals a fresh ping frame and sends it over Bluetooth and to the internet.
    @discardableResult
    private func sendPing(to friend: FriendID) -> Bool {
        guard let group, let frame = seal(.ping(PingPacket(from: group.memberID, to: friend))) else { return false }
        broadcast(frame, toInternet: true)
        return true
    }

    private func cancelPendingPingCopies() {
        for work in pendingPingCopies.values { work.cancel() }
        pendingPingCopies.removeAll()
    }

    /// Emits `pingReceived` unless one was emitted for `sender` less than
    /// `pingEventInterval` ago. The name is the sender's known one, or empty; `at` is when
    /// the sender sent it, never later than now.
    private func notePingReceived(from sender: FriendID, sentAt: Date, now: Date) {
        if let last = lastPingEventAt[sender] {
            let elapsed = now.timeIntervalSince(last)
            if elapsed >= 0, elapsed < Self.pingEventInterval { return }
        }
        lastPingEventAt[sender] = now
        if lastPingEventAt.count > Self.pingSendersTracked {
            lastPingEventAt = lastPingEventAt.filter { _, at in
                let elapsed = now.timeIntervalSince(at)
                return elapsed >= 0 && elapsed < Self.pingEventInterval
            }
        }
        let name = friendTable.entries[sender]?.name ?? ""
        groupCounters.pingEvents += 1
        eventsOut.send(.pingReceived(from: sender, name: name, at: min(sentAt, now)))
        appendLog("ping received")
    }

    // MARK: - Sending (queue)

    private func tick(generation: UInt64) {
        guard isRunning, generation == runGeneration else { return }
        reloadStoreIfUnavailable(trigger: "tick", logsWhenStillUnavailable: false)
        applySharingFlipIfDue()
        sendPositionIfDue(.timer)
        nearbyPhoneCount = mesh.recentSenderCount()
        if crowdHasFix, usableFix() == nil {
            // The fix went stale (or location was refused without an event): stop reporting it.
            feedCrowdFix()
        }
        removeSilentFriends()
        reportDecryptFailuresIfDue(now: clock.now(), force: false)
        publishStatus()
        refreshDiagnostics()
    }

    /// The one place that decides whether a position is due: running in a group, and the
    /// last position went out at least one interval ago (the timer gets a little slack, see
    /// `timerSlackFraction`). A wall clock that stepped back makes a send due.
    /// Returns whether a position was sent.
    @discardableResult
    private func sendPositionIfDue(_ trigger: SendTrigger) -> Bool {
        guard isRunning, group != nil else { return false }
        if let last = lastPositionSendAt {
            let elapsed = clock.now().timeIntervalSince(last)
            let interval = configuration.bluetoothSendInterval
            let slack = trigger == .timer ? interval * Self.timerSlackFraction : 0
            if elapsed >= 0, elapsed < interval - slack { return false }
        }
        sendPosition(trigger: trigger, withProfile: false)
        return true
    }

    /// A fix arrived between Bluetooth sends: when it moved at least the threshold from the
    /// last published fix (`InternetPositionCadence.isMove`), it goes to the internet now,
    /// alone; Bluetooth gets it at its own next send. Anything else waits for that send.
    private func publishMoveToInternetIfDue() {
        guard isRunning, group != nil, let courier, let position = positionPacket() else { return }
        let now = clock.now()
        guard internetCadence.isMove(position.state),
              let frame = seal(.position(position)) else { return }
        if courier.publishOwn(frame) {
            internetCadence.recordPublished(position.state, at: now)
        }
    }

    /// Broadcasts a position now and records the send. Every Nth position also carries a
    /// profile (`withProfile` forces one). A send not made by the timer (`trigger` other
    /// than `.timer`; nil for a state change) restarts the timer, so the next timer send
    /// comes one full interval later.
    ///
    /// The position also goes to the internet when `internetCadence` says so; a profile
    /// always does. The cadence counts a position as published only when the courier took
    /// it, so a refused one (unreachable, too many in flight) is offered again next time.
    private func sendPosition(trigger: SendTrigger?, withProfile: Bool) {
        guard let position = positionPacket(), let frame = seal(.position(position)) else { return }
        let now = clock.now()
        let toInternet = courier != nil && internetCadence.shouldPublish(position.state, now: now)
        if broadcast(frame, toInternet: toInternet) {
            internetCadence.recordPublished(position.state, at: now)
        }
        lastPositionSendAt = now
        positionSends += 1
        if withProfile || positionSends % configuration.profileEveryNthPosition == 0,
           let profile = profilePacket(), let frame = seal(profile) {
            broadcast(frame, toInternet: true)
        }
        if trigger != .timer {
            restartTimer()
        }
    }

    /// Every outgoing group frame for all neighbours goes through here: always over
    /// Bluetooth, and to the internet too when `toInternet` is set and there is a courier.
    /// Returns whether the courier took the frame.
    @discardableResult
    private func broadcast(_ frame: MeshFrame, toInternet: Bool) -> Bool {
        mesh.send(frame, to: .all)
        guard toInternet, let courier else { return false }
        return courier.publishOwn(frame)
    }

    /// A frame for one direct neighbour only (the catch-up after `hello`).
    private func send(_ frame: MeshFrame, toOnly linkID: LinkID) {
        mesh.send(frame, to: .only(linkID))
    }

    /// Seals one of this phone's packets into a frame. Pure apart from the header,
    /// which comes from the mesh; nil when in no group or on an encoding error.
    private func seal(_ packet: GroupPacket) -> MeshFrame? {
        guard let group else { return nil }
        do {
            let plaintext = try packet.encoded()
            let header = mesh.makeHeader(
                type: packet.frameType,
                payloadLength: PacketSealer.payloadLength(plaintextCount: plaintext.count)
            )
            return try PacketSealer.seal(plaintext, header: header, cipher: group.cipher)
        } catch {
            Log.engine.error("could not seal a packet of type \(packet.frameType.rawValue, privacy: .public)")
            return nil
        }
    }

    private func positionPacket() -> PositionPacket? {
        guard let group else { return nil }
        let battery = environment.batteryPercent()
        var packet = PositionPacket(memberID: group.memberID, state: currentPositionState(), battery: battery)
        if (try? packet.encoded()) == nil {
            // A fix the wire format cannot carry (out of range): send "no fix" instead.
            packet.state = .noFix
        }
        return packet
    }

    private func profilePacket() -> GroupPacket? {
        guard let group else { return nil }
        return .profile(ProfilePacket(memberID: group.memberID, name: persisted.displayName))
    }

    private func currentPositionState() -> PositionPacket.State {
        applySharingFlipIfDue()
        guard persisted.isSharing else { return .paused }
        guard let fix = usableFix() else { return .noFix }
        return .fix(PositionPacket.Fix(
            time: fix.timestamp,
            coordinate: fix.coordinate,
            accuracyMeters: Self.wireAccuracy(fix.accuracyMeters)
        ))
    }

    /// The fix a position may carry: none while location is denied or restricted (the
    /// fix from before the refusal must not go out), and none older than `maxFixAge`.
    private func usableFix() -> LocationFix? {
        let authorization = location.authorization
        guard authorization != .denied, authorization != .restricted, let fix = location.lastFix else { return nil }
        guard clock.now().timeIntervalSince(fix.timestamp) <= Self.maxFixAge else { return nil }
        return fix
    }

    /// Flips `isSharing` once the clock passes `sharingFlipsAt`, in either direction.
    private func applySharingFlipIfDue() {
        guard let flipsAt = persisted.sharingFlipsAt, clock.now() >= flipsAt else { return }
        persisted.isSharing.toggle()
        persisted.sharingFlipsAt = nil
        save()
        appendLog(persisted.isSharing ? "sharing resumed (pause ended)" : "sharing paused (share time ended)")
        publishStatus()
    }

    /// Removes the friends not heard from for an hour and keeps the stored list in step.
    private func removeSilentFriends() {
        let removed = friendTable.removeSilentMembers(nowMillis: Self.millis(clock.now()))
        guard removed > 0 else { return }
        appendLog("members not heard from for an hour removed: \(removed)")
        persistKnownFriendsIfChanged()
        publishFriends()
    }

    private func persistKnownFriendsIfChanged() {
        let known = friendTable.knownFriends
        guard known != persisted.knownFriends else { return }
        persisted.knownFriends = known
        save()
    }

    // MARK: - Receiving (queue)

    /// A frame the mesh heard over Bluetooth (any group, ours or not): offered to the
    /// bridge, then ingested.
    private func handleMeshFrame(_ received: ReceivedFrame) {
        lastBluetoothFrameAt = received.receivedAt
        courier?.offerForBridge(received.frame)
        ingest(received.frame, source: .bluetooth, at: received.receivedAt)
    }

    /// A frame the courier fetched (`source` is `.internet` or `.bridge`). Only ingested:
    /// never sent over Bluetooth, never offered to the bridge.
    private func handleInternetFrame(_ frame: MeshFrame, source: Source, at receivedAt: Date) {
        guard isRunning else { return }
        ingest(frame, source: source, at: receivedAt)
    }

    /// Every incoming group frame goes through here, whatever carried it. Applies the
    /// group-level acceptance rules (WIRE_FORMAT §6 rules 5 and 6, and rule 7 for frames
    /// that did not come over Bluetooth); an accepted frame may also trigger a due position
    /// send. Call on the engine queue.
    func ingest(_ frame: MeshFrame, source: Source, at now: Date) {
        dispatchPrecondition(condition: .onQueue(queue))
        if source != .bluetooth, now.timeIntervalSince(frame.header.sentAt) > Self.maxInternetPacketAge {
            groupCounters.tooOld += 1
            return
        }
        guard let group else {
            groupCounters.otherGroup += 1
            return
        }
        switch PacketSealer.open(frame, cipher: group.cipher) {
        case .notOurGroup:
            groupCounters.otherGroup += 1
        case .authenticationFailed:
            groupCounters.decryptFailures += 1
            unreportedDecryptFailures += 1
            reportDecryptFailuresIfDue(now: now, force: false)
        case .malformed:
            groupCounters.malformed += 1
        case .packet(let packet):
            if case .ping(let ping) = packet, ping.to != group.memberID, ping.from != group.memberID {
                groupCounters.pingsForOthers += 1
                return
            }
            let result = friendTable.accept(
                packet,
                sentAtMillis: frame.header.sentAtMillis,
                source: source,
                myID: group.memberID,
                nowMillis: Self.millis(now)
            )
            switch result {
            case .failure(.ownPacket):
                groupCounters.ownPackets += 1
            case .failure(.replayed):
                groupCounters.replayed += 1
            case .failure(.fromTheFuture):
                groupCounters.fromTheFuture += 1
            case .success(let accepted) where accepted.onlySourceUpgraded:
                groupCounters.sourceUpgrades += 1
                publishFriends()
            case .success(let accepted):
                groupCounters.accepted += 1
                if accepted.isFirstFromMember {
                    appendLog("first packet from a group member")
                }
                if case .ping(let ping) = packet {
                    notePingReceived(from: ping.from, sentAt: frame.header.sentAt, now: now)
                }
                // A new name, or a member evicted by the size cap.
                persistKnownFriendsIfChanged()
                publishFriends()
                sendPositionIfDue(.groupFrame)
            }
        }
    }

    private func reportDecryptFailuresIfDue(now: Date, force: Bool) {
        guard unreportedDecryptFailures > 0 else { return }
        if !force, let last = lastDecryptFailureReport,
           now.timeIntervalSince(last) < Self.decryptFailureLogInterval {
            return
        }
        appendLog("frames with our group tag failed to decrypt: \(unreportedDecryptFailures)")
        unreportedDecryptFailures = 0
        lastDecryptFailureReport = now
    }

    // MARK: - Other callbacks (queue)

    private func handleNeighbourChange(_ change: NeighbourChange) {
        switch change {
        case .ready(let linkID, let session):
            readyLinks[linkID] = session
            appendLog("neighbour ready")
            if isRunning {
                // Catch-up for the new neighbour: a fresh position and a profile, on that link only.
                if let position = positionPacket(), let frame = seal(.position(position)) {
                    send(frame, toOnly: linkID)
                }
                if let profile = profilePacket(), let frame = seal(profile) {
                    send(frame, toOnly: linkID)
                }
            }
        case .gone(let linkID):
            guard readyLinks.removeValue(forKey: linkID) != nil else { return }
            appendLog("link closed")
        }
        publishStatus()
        refreshDiagnostics()
    }

    /// The courier's reachability changed: log it (no payload, no tag) and report it.
    private func handleInternetStatusChange() {
        let reachability = courier?.status().reachability ?? .unknown
        if reachability != loggedReachability {
            loggedReachability = reachability
            switch reachability {
            case .reachable: appendLog("internet reachable")
            case .unreachable: appendLog("internet unreachable")
            case .unknown: break
            }
        }
        publishStatus()
        refreshDiagnostics()
    }

    private func handleAvailability(_ availability: LinkLayerAvailability) {
        updateBluetooth(Self.bluetoothStatus(availability))
        publishStatus()
        refreshDiagnostics()
    }

    private func handleLocationEvent(_ event: LocationEvent) {
        switch event {
        case .fix(let fix):
            if selfState.updatedAt == nil {
                appendLog("first location fix")
            }
            selfState = Self.selfState(fix: fix, heading: selfState.headingDegrees)
            meOut.update(selfState)
            if !sendPositionIfDue(.locationFix) {
                publishMoveToInternetIfDue()
            }
            feedCrowdFix()
        case .heading(let heading):
            selfState = SelfState(
                coordinate: selfState.coordinate,
                accuracyMeters: selfState.accuracyMeters,
                headingDegrees: heading,
                updatedAt: selfState.updatedAt
            )
            meOut.update(selfState)
        case .authorization(let authorization):
            updateLocationPermission(Self.permission(authorization))
            if authorization == .denied || authorization == .restricted, selfState.coordinate != nil {
                // Positions stop carrying the old fix (`usableFix`); the own view drops it too.
                selfState = SelfState(headingDegrees: selfState.headingDegrees)
                meOut.update(selfState)
            }
            publishStatus()
        }
    }

    private func handleLifecycle(_ event: AppLifecycleEvent) {
        switch event {
        case .didBecomeActive:
            appendLog("app became active")
            reloadStoreIfUnavailable(trigger: "app became active")
        case .didEnterBackground:
            appendLog("app entered background")
        }
    }

    /// Loads the store again after a load reported it unavailable. When the state is
    /// found, it replaces whatever is in memory and the engine resumes as `init` would
    /// have: it restarts when the state says it was running in a group. `trigger` is fixed
    /// English wording for the log. The tick retries quietly (`logsWhenStillUnavailable`
    /// false) so a long wait does not fill the log.
    private func reloadStoreIfUnavailable(trigger: String, logsWhenStillUnavailable: Bool = true) {
        guard !storeReadable else { return }
        switch store.load() {
        case .unavailable:
            if logsWhenStillUnavailable {
                appendLog("stored state still unavailable (\(trigger))")
            }
        case .empty:
            storeReadable = true
            appendLog("stored state readable, nothing stored (\(trigger))")
            save()
        case .found(let stored):
            storeReadable = true
            let restored = Self.restore(stored, nowMillis: Self.millis(clock.now()))
            persisted = restored.state
            group = restored.group
            friendTable = restored.table
            groupDidChange()
            applyCrowdSharing()
            appendLog("stored state loaded (\(trigger))")
            if isRunning {
                if !persisted.wasRunning {
                    persisted.wasRunning = true
                    save()
                }
                if group != nil {
                    sendPosition(trigger: nil, withProfile: true)
                }
            } else if persisted.wasRunning, group != nil {
                startTransports(logText: "restarted after the stored state became readable")
            } else {
                armSharingFlipJob()
            }
            publishFriends()
            publishStatus()
            refreshDiagnostics()
        }
    }

    private func updateBluetooth(_ status: BluetoothStatus) {
        guard status != bluetooth else { return }
        bluetooth = status
        appendLog("bluetooth availability: \(status)")
    }

    private func updateLocationPermission(_ permission: LocationPermission) {
        guard permission != locationPermission else { return }
        locationPermission = permission
        appendLog("location authorization: \(permission)")
        applyCrowdSharing()
        feedCrowdFix()
    }

    // MARK: - Crowd (queue)

    /// The reporter shares while the user's consent is on and location is not refused.
    private func applyCrowdSharing() {
        crowdReporter?.setSharing(persisted.crowdSharing && locationPermission != .denied)
    }

    /// Gives the reporter the fix positions may carry (`usableFix`), or nil.
    private func feedCrowdFix() {
        guard let crowdReporter else { return }
        let fix = usableFix()
        crowdHasFix = fix != nil
        crowdReporter.update(fix: fix.map { (coordinate: $0.coordinate, accuracyMeters: $0.accuracyMeters, time: $0.timestamp) })
    }

    /// A failed crowd report or fetch. `line` is fixed wording and an error type name; the
    /// same line is logged at most once per `crowdFailureLogInterval`.
    private func noteCrowdFailure(_ line: String) {
        let now = clock.now()
        if let last = crowdFailureLoggedAt[line] {
            let elapsed = now.timeIntervalSince(last)
            if elapsed >= 0, elapsed < Self.crowdFailureLogInterval { return }
        }
        if crowdFailureLoggedAt.count >= 16 {
            crowdFailureLoggedAt.removeAll()
        }
        crowdFailureLoggedAt[line] = now
        appendLog(line)
    }

    // MARK: - Timed sharing while stopped (queue)

    /// While stopped, no tick runs: a timed share or pause gets one job at its flip time,
    /// so the `status` stream shows the flip on time. Cancels any earlier job.
    private func armSharingFlipJob() {
        sharingFlipWork?.cancel()
        sharingFlipWork = nil
        sharingFlipGeneration &+= 1
        guard !isRunning, let flipsAt = persisted.sharingFlipsAt else { return }
        let generation = sharingFlipGeneration
        let delay = max(0, flipsAt.timeIntervalSince(clock.now()))
        sharingFlipWork = scheduler.schedule(after: delay) { [weak self] in
            self?.hop { $0.sharingFlipJobFired(generation: generation) }
        }
    }

    private func sharingFlipJobFired(generation: UInt64) {
        guard generation == sharingFlipGeneration, !isRunning else { return }
        sharingFlipWork = nil
        applySharingFlipIfDue()
        publishStatus()
        if persisted.sharingFlipsAt != nil {
            // The scheduler ran ahead of the wall clock: wait for the rest.
            armSharingFlipJob()
        }
    }

    // MARK: - Output (queue)

    /// The sharing state is derived from the clock, so a timed share or pause shows as
    /// flipped once its time has passed even while stopped (the stored value flips at the
    /// next tick or position).
    private func makeStatus() -> FriendFinderStatus {
        let sharing = effectiveSharing(now: clock.now())
        return FriendFinderStatus(
            isRunning: isRunning,
            bluetooth: bluetooth,
            location: locationPermission,
            // The courier keeps its last reachability after stop(): a stopped finder reads false.
            internetReachable: isRunning && (courier?.status().reachable ?? false),
            nearbyLinkCount: readyLinks.count,
            isSharing: sharing.isSharing,
            sharingResumesAt: sharing.flipsAt,
            displayName: persisted.displayName,
            group: group.map { GroupSummary(tag: $0.cipher.tag, myID: $0.memberID) },
            isCrowdSharing: persisted.crowdSharing,
            crowdAvailable: crowdReporter != nil,
            nearbyPhoneCount: isRunning ? nearbyPhoneCount : 0,
            // Stub: implemented in the engine wiring commit.
            isOrganizer: false,
            venueAvailable: venue != nil,
            announcementsAvailable: configuration.organizerPublicKeyHex != nil
        )
    }

    private func effectiveSharing(now: Date) -> (isSharing: Bool, flipsAt: Date?) {
        if let flipsAt = persisted.sharingFlipsAt, now >= flipsAt {
            return (!persisted.isSharing, nil)
        }
        return (persisted.isSharing, persisted.sharingFlipsAt)
    }

    private func publishStatus() {
        statusOut.update(makeStatus())
    }

    private func publishFriends() {
        friendsOut.update(friendTable.states)
    }

    private func refreshDiagnostics() {
        let neighbours = mesh.neighbours()
        let links = link.links()
            .sorted { $0.id.rawValue < $1.id.rawValue }
            .map { info in
                Diagnostics.Link(
                    id: info.id.rawValue,
                    role: info.role == .central ? .central : .peripheral,
                    rssi: info.rssi,
                    writeLimit: info.writeLimit,
                    neighbourSession: neighbours[info.id]?.description
                )
            }
        let counters = mesh.counters()
        let internetStatus = courier?.status()
        diagnosticsValue = Diagnostics(
            links: links,
            framesSent: counters.sent,
            framesReceived: counters.received,
            framesRelayed: counters.relayed,
            framesDropped: counters.dropped,
            lastBluetoothFrameAt: lastBluetoothFrameAt,
            lastInternetPacketAt: internetStatus?.lastPacketAt,
            lastInternetPublishAt: internetStatus?.lastPublishAt,
            lastInternetError: internetStatus?.lastError,
            recentLog: recentLog
        )
        diagnosticsOut.update(diagnosticsValue)
    }

    /// Adds a line to `Diagnostics.recentLog` and to the unified log. `text` must be fixed
    /// English wording plus counts or enum names: never a coordinate, key, name or packet bytes.
    private func appendLog(_ text: String) {
        let line = "\(Self.timestampStyle.format(clock.now())) \(text)"
        recentLog.append(line)
        if recentLog.count > Self.logCapacity {
            recentLog.removeFirst(recentLog.count - Self.logCapacity)
        }
        Log.engine.info("\(text, privacy: .public)")
    }

    /// Does nothing while the store is unavailable, so a state built without the stored
    /// one can never overwrite it.
    private func save() {
        guard storeReadable else { return }
        store.save(persisted)
    }

    private func hop(_ work: @escaping @Sendable (FriendFinderEngine) -> Void) {
        queue.async { [weak self] in
            guard let self else { return }
            work(self)
        }
    }

    // MARK: - Mapping

    /// The configuration with its intervals clamped: Bluetooth sends at least 0.5 s apart,
    /// internet sends and fetches at least 1 s apart, a profile at least with every position,
    /// a move threshold of at least 0 m. A value that is not finite takes the default.
    static func effectiveConfiguration(_ requested: FriendFinderConfiguration) -> FriendFinderConfiguration {
        let defaults = FriendFinderConfiguration()
        var effective = requested
        effective.bluetoothSendInterval = clampedInterval(
            requested.bluetoothSendInterval, minimum: minimumBluetoothSendInterval, fallback: defaults.bluetoothSendInterval)
        effective.internetSendInterval = clampedInterval(
            requested.internetSendInterval, minimum: minimumInternetInterval, fallback: defaults.internetSendInterval)
        effective.internetFetchInterval = clampedInterval(
            requested.internetFetchInterval, minimum: minimumInternetInterval, fallback: defaults.internetFetchInterval)
        effective.profileEveryNthPosition = max(1, requested.profileEveryNthPosition)
        effective.internetMoveThresholdMeters = requested.internetMoveThresholdMeters.isFinite
            ? max(0, requested.internetMoveThresholdMeters)
            : defaults.internetMoveThresholdMeters
        return effective
    }

    private static func clampedInterval(_ value: TimeInterval, minimum: TimeInterval, fallback: TimeInterval) -> TimeInterval {
        guard value.isFinite else { return fallback }
        return max(minimum, value)
    }

    /// The in-memory state for a stored one. A stored key of the wrong size is forgotten
    /// rather than run with; restored friends count as heard at `nowMillis`.
    private static func restore(
        _ stored: PersistedState,
        nowMillis: UInt64
    ) -> (state: PersistedState, group: GroupContext?, table: FriendTable) {
        var state = stored
        let group = stored.group.flatMap(makeGroupContext)
        if stored.group != nil, group == nil {
            state.group = nil
            state.knownFriends = []
        }
        let table = group == nil ? FriendTable() : FriendTable(restoring: state.knownFriends, nowMillis: nowMillis)
        return (state, group, table)
    }

    private static func makeGroupContext(_ stored: PersistedState.Group) -> GroupContext? {
        guard let key = GroupKey(rawValue: stored.key) else { return nil }
        return GroupContext(key: key, cipher: GroupCipher(key: key), memberID: FriendID(rawValue: stored.memberID))
    }

    static func bluetoothStatus(_ availability: LinkLayerAvailability) -> BluetoothStatus {
        switch availability {
        case .unknown: return .unknown
        case .unsupported: return .unsupported
        case .unauthorized: return .unauthorized
        case .poweredOff: return .poweredOff
        case .ready: return .ready
        }
    }

    static func permission(_ authorization: LocationAuthorization) -> LocationPermission {
        switch authorization {
        case .notDetermined: return .notDetermined
        case .denied, .restricted: return .denied
        case .whenInUse: return .whenInUse
        case .always: return .always
        }
    }

    /// Metres to the wire's 0–254, rounded; nil (unknown) for a negative or non-finite value.
    static func wireAccuracy(_ meters: Double) -> UInt8? {
        guard meters.isFinite, meters >= 0 else { return nil }
        return UInt8(min(254, meters.rounded()))
    }

    private static func selfState(fix: LocationFix?, heading: Double?) -> SelfState {
        SelfState(
            coordinate: fix?.coordinate,
            accuracyMeters: fix?.accuracyMeters,
            headingDegrees: heading,
            updatedAt: fix?.timestamp
        )
    }

    private static func millis(_ date: Date) -> UInt64 {
        UInt64(max(0, (date.timeIntervalSince1970 * 1000).rounded(.down)))
    }
}
