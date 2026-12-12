import Foundation

/// The `FriendFinder` implementation: group state, location, packet sealing and the mesh.
///
/// Concurrency: one private serial queue owns every mutable property. Public synchronous
/// methods enter it with `queue.sync`; callbacks from the mesh, location and environment
/// hop onto it with `queue.async`. Code on the queue may call `MeshRelay`, the link layer
/// and the location source synchronously: none of them ever waits on this queue, and every
/// handler this engine registers only hops with `async`.
///
/// Transports: Bluetooth only in this milestone. Outgoing group frames go through
/// `broadcast(_:)` and incoming ones through `ingest(_:source:at:)`, which do not care where a
/// frame goes to or comes from, so the internet path can plug in there later.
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
        /// Not used yet: the internet transport arrives in the next milestone.
        var internet: (any InternetTransport)?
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
        /// Carried this phone's own member ID.
        var ownPackets = 0
    }

    private struct GroupContext {
        let key: GroupKey
        let cipher: GroupCipher
        let memberID: FriendID
    }

    private static let logCapacity = 200
    private static let decryptFailureLogInterval: TimeInterval = 60
    private static let timestampStyle = Date.ISO8601FormatStyle(includingFractionalSeconds: true)

    private let configuration: FriendFinderConfiguration
    private let link: LinkLayer
    private let location: LocationSource
    private let store: GroupStore
    private let environment: AppEnvironment
    private let clock: WallClock
    /// Kept for the next milestone; nothing reads it yet.
    private let internet: (any InternetTransport)?
    private let mesh: MeshRelay
    private let tickTimer: RepeatingTick
    private let queue = DispatchQueue(label: "app.findme.FriendFinderKit.engine")

    private let friendsOut: Broadcaster<[FriendState]>
    private let meOut: Broadcaster<SelfState>
    private let eventsOut: Broadcaster<FriendFinderEvent>
    private let statusOut: Broadcaster<FriendFinderStatus>
    private let diagnosticsOut: Broadcaster<Diagnostics>

    // MARK: Queue-confined state

    private var persisted: PersistedState
    private var group: GroupContext?
    private var friendTable: FriendTable
    private var isRunning = false
    /// Bumped on every start and stop, so a tick from an earlier run does nothing.
    private var runGeneration: UInt64 = 0
    private var tickCount = 0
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

    // MARK: - Init

    /// Builds the engine. When the stored state says the engine was running and there is a
    /// group, the mesh, location and the tick start before this returns, without asking for
    /// any permission (state restoration after a relaunch by iOS).
    init(configuration: FriendFinderConfiguration, dependencies: Dependencies) {
        self.configuration = configuration
        self.link = dependencies.link
        self.location = dependencies.location
        self.store = dependencies.store
        self.environment = dependencies.environment
        self.clock = dependencies.clock
        self.internet = dependencies.internet
        self.mesh = MeshRelay(link: dependencies.link, clock: dependencies.clock, scheduler: dependencies.scheduler)
        self.tickTimer = RepeatingTick(scheduler: dependencies.scheduler)

        let stored = dependencies.store.load() ?? PersistedState()
        let restoredGroup = stored.group.flatMap(Self.makeGroupContext)
        var state = stored
        if stored.group != nil, restoredGroup == nil {
            // A stored key of the wrong size: forget it rather than run with no usable key.
            state.group = nil
            state.knownFriends = []
        }
        let table = restoredGroup == nil ? FriendTable() : FriendTable(restoring: state.knownFriends)
        let initialSelf = Self.selfState(fix: dependencies.location.lastFix, heading: nil)
        self.persisted = state
        self.group = restoredGroup
        self.friendTable = table
        self.bluetooth = Self.bluetoothStatus(dependencies.link.availability)
        self.locationPermission = Self.permission(dependencies.location.authorization)
        self.selfState = initialSelf

        self.friendsOut = Broadcaster(initial: table.states, replaysLatest: true, bufferSize: 1)
        self.meOut = Broadcaster(initial: initialSelf, replaysLatest: true, bufferSize: 1)
        self.eventsOut = Broadcaster(initial: nil, replaysLatest: false, bufferSize: 16)
        self.statusOut = Broadcaster(initial: FriendFinderStatus(), replaysLatest: true, bufferSize: 1)
        self.diagnosticsOut = Broadcaster(initial: Diagnostics(), replaysLatest: true, bufferSize: 1)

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

        queue.sync {
            if persisted.wasRunning, group != nil {
                startTransports(logText: "restarted after relaunch")
            }
            publishStatus()
            refreshDiagnostics()
        }
    }

    deinit {
        // No other reference exists, so the confined state is safe to read here.
        tickTimer.cancel()
        if isRunning {
            mesh.stop()
            location.stop()
        }
        friendsOut.finish()
        meOut.finish()
        eventsOut.finish()
        statusOut.finish()
        diagnosticsOut.finish()
    }

    // MARK: - FriendFinder

    /// Asks for location permission (without waiting for the answer), then starts location,
    /// the mesh and the send tick. Starting with no group is allowed: the phone only relays.
    /// - Throws: `.locationUnauthorized` when location is already denied or restricted,
    ///   `.bluetoothUnauthorized` when the link layer already reports `.unauthorized`.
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

    func join(_ invite: GroupInvite) throws {
        guard let key = invite.key else { throw FriendFinderError.invalidInvite }
        queue.sync {
            adopt(key: key, inviterName: invite.inviterName, logText: "group joined")
        }
    }

    func leaveGroup() {
        queue.sync {
            guard group != nil else { return }
            group = nil
            friendTable = FriendTable()
            persisted.group = nil
            persisted.knownFriends = []
            save()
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
                broadcast(frame)
            }
            publishStatus()
        }
    }

    var friends: AsyncStream<[FriendState]> { friendsOut.stream() }

    var me: AsyncStream<SelfState> { meOut.stream() }

    /// Nothing is emitted yet: pings arrive in a later milestone.
    var events: AsyncStream<FriendFinderEvent> { eventsOut.stream() }

    var status: AsyncStream<FriendFinderStatus> { statusOut.stream() }

    var diagnostics: AsyncStream<Diagnostics> { diagnosticsOut.stream() }

    /// Does nothing in this milestone: "Come to me" pings arrive in a later one.
    func ping(_ friend: FriendID) async {}

    /// `setSharing(false, until: t)` pauses: positions go out marked paused, with no
    /// coordinate, and sharing resumes on the first tick after the clock passes `t`
    /// (`nil`: paused until changed). `setSharing(true, until: _)` resumes at once;
    /// `until` is ignored then. When running in a group, a position goes out at once.
    func setSharing(_ on: Bool, until: Date?) {
        queue.sync {
            if on {
                persisted.isSharing = true
                persisted.sharingResumesAt = nil
                appendLog("sharing resumed")
            } else {
                persisted.isSharing = false
                persisted.sharingResumesAt = until
                appendLog(until == nil ? "sharing paused" : "sharing paused with a resume time")
            }
            save()
            if isRunning, let position = positionPacket(), let frame = seal(position) {
                broadcast(frame)
            }
            publishStatus()
        }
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

    // MARK: - Start and stop (queue)

    private func startOnQueue() throws {
        location.requestAuthorization()
        let authorization = location.authorization
        updateLocationPermission(Self.permission(authorization))
        if authorization == .denied || authorization == .restricted {
            appendLog("start refused: location not authorized")
            publishStatus()
            throw FriendFinderError.locationUnauthorized
        }
        let availability = link.availability
        updateBluetooth(Self.bluetoothStatus(availability))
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
        tickCount = 0
        location.start()
        mesh.start()
        updateBluetooth(Self.bluetoothStatus(link.availability))
        let generation = runGeneration
        tickTimer.start(interval: configuration.bluetoothSendInterval) { [weak self] in
            self?.hop { $0.tick(generation: generation) }
        }
        appendLog(logText)
        resumeSharingIfDue()
        publishStatus()
        refreshDiagnostics()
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
        mesh.stop()
        location.stop()
        readyLinks.removeAll()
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
        appendLog(logText)
        publishFriends()
        publishStatus()
    }

    // MARK: - Sending (queue)

    private func tick(generation: UInt64) {
        guard isRunning, generation == runGeneration else { return }
        tickCount += 1
        resumeSharingIfDue()
        if let position = positionPacket(), let frame = seal(position) {
            broadcast(frame)
        }
        let every = max(1, configuration.profileEveryNthPosition)
        if tickCount % every == 0, let profile = profilePacket(), let frame = seal(profile) {
            broadcast(frame)
        }
        reportDecryptFailuresIfDue(now: clock.now(), force: false)
        publishStatus()
        refreshDiagnostics()
    }

    /// Every outgoing group frame for all neighbours goes through here.
    private func broadcast(_ frame: MeshFrame) {
        mesh.send(frame, to: .all)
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

    private func positionPacket() -> GroupPacket? {
        guard let group else { return nil }
        let battery = environment.batteryPercent()
        var packet = PositionPacket(memberID: group.memberID, state: currentPositionState(), battery: battery)
        if (try? packet.encoded()) == nil {
            // A fix the wire format cannot carry (out of range): send "no fix" instead.
            packet.state = .noFix
        }
        return .position(packet)
    }

    private func profilePacket() -> GroupPacket? {
        guard let group else { return nil }
        return .profile(ProfilePacket(memberID: group.memberID, name: persisted.displayName))
    }

    private func currentPositionState() -> PositionPacket.State {
        guard persisted.isSharing else { return .paused }
        guard let fix = location.lastFix else { return .noFix }
        return .fix(PositionPacket.Fix(
            time: fix.timestamp,
            coordinate: fix.coordinate,
            accuracyMeters: Self.wireAccuracy(fix.accuracyMeters)
        ))
    }

    private func resumeSharingIfDue() {
        guard !persisted.isSharing, let resumesAt = persisted.sharingResumesAt, clock.now() >= resumesAt else { return }
        persisted.isSharing = true
        persisted.sharingResumesAt = nil
        save()
        appendLog("sharing resumed (pause ended)")
        publishStatus()
    }

    // MARK: - Receiving (queue)

    private func handleMeshFrame(_ received: ReceivedFrame) {
        lastBluetoothFrameAt = received.receivedAt
        ingest(received.frame, source: .bluetooth, at: received.receivedAt)
    }

    /// Every incoming group frame goes through here, whatever carried it. Applies the
    /// group-level acceptance rules (WIRE_FORMAT §6 rules 5 and 6). Call on the engine queue.
    func ingest(_ frame: MeshFrame, source: Source, at now: Date) {
        dispatchPrecondition(condition: .onQueue(queue))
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
            case .success(let accepted):
                groupCounters.accepted += 1
                if accepted.isFirstFromMember {
                    appendLog("first packet from a group member")
                }
                if accepted.nameChanged {
                    persisted.knownFriends = friendTable.knownFriends
                    save()
                }
                publishFriends()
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
                if let position = positionPacket(), let frame = seal(position) {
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
            publishStatus()
        }
    }

    private func handleLifecycle(_ event: AppLifecycleEvent) {
        switch event {
        case .didBecomeActive: appendLog("app became active")
        case .didEnterBackground: appendLog("app entered background")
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
    }

    // MARK: - Output (queue)

    private func makeStatus() -> FriendFinderStatus {
        FriendFinderStatus(
            isRunning: isRunning,
            bluetooth: bluetooth,
            location: locationPermission,
            internetReachable: false,
            nearbyLinkCount: readyLinks.count,
            isSharing: persisted.isSharing,
            sharingResumesAt: persisted.isSharing ? nil : persisted.sharingResumesAt,
            displayName: persisted.displayName,
            group: group.map { GroupSummary(tag: $0.cipher.tag, myID: $0.memberID) }
        )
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
        diagnosticsValue = Diagnostics(
            links: links,
            framesSent: counters.sent,
            framesReceived: counters.received,
            framesRelayed: counters.relayed,
            framesDropped: counters.dropped,
            lastBluetoothFrameAt: lastBluetoothFrameAt,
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

    private func save() {
        store.save(persisted)
    }

    private func hop(_ work: @escaping @Sendable (FriendFinderEngine) -> Void) {
        queue.async { [weak self] in
            guard let self else { return }
            work(self)
        }
    }

    // MARK: - Mapping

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
