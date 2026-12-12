import Foundation
@testable import FriendFinderKit

/// One phone: its fakes and the engine built on them. `engine` can be released and
/// rebuilt on the same fakes to simulate a relaunch.
final class EngineNode {
    let link: InMemoryLinkLayer
    let location: FakeLocationSource
    let store: InMemoryGroupStore
    let environment: FakeAppEnvironment
    /// This node's handle on the harness's `InMemoryInternet`; nil means Bluetooth only.
    var internet: InMemoryInternet.Client?
    /// This node's crowd service; nil means no crowd counts.
    var crowd: InMemoryCrowdService?
    /// This node's venue service; nil means no places and no backend announcements.
    var venue: InMemoryVenueService?
    /// This node's UWB radio; nil means none (the engine takes `makePrecisionRanging()`, which
    /// is `UnsupportedRanging` on macOS).
    var ranging: FakeRanging?
    /// Replaces the harness's configuration for this node when set.
    var configuration: FriendFinderConfiguration?
    var engine: FriendFinderEngine!

    init(link: InMemoryLinkLayer, location: FakeLocationSource, store: InMemoryGroupStore, environment: FakeAppEnvironment) {
        self.link = link
        self.location = location
        self.store = store
        self.environment = environment
    }

    var name: String { link.name }

    /// This node's member ID; traps when it is in no group.
    var memberID: FriendID { engine.currentStatus().group!.myID }

    /// The friend with `id` as this node sees it.
    func friend(_ id: FriendID) -> FriendState? {
        engine.currentFriends().first { $0.id == id }
    }
}

/// Engines on one fake network, one manual scheduler and one manual wall clock.
///
/// Time only moves through `advance(_:)`, which moves the clock and the scheduler
/// together in 0.25 s steps, runs due work (ticks, relays), waits for every engine to be
/// idle and delivers everything queued. Nothing sleeps.
final class EngineHarness {
    static let step: TimeInterval = 0.25

    let network = InMemoryLinkNetwork()
    let scheduler = ManualMeshScheduler()
    let clock = ManualWallClock()
    let configuration: FriendFinderConfiguration
    /// The jitter every engine built from now on adds to its announcement re-send rounds.
    var announcementJitter: TimeInterval = 0
    /// The internet the nodes built with `internet: true` share.
    let internet: InMemoryInternet
    /// Wall-clock seconds that pass per scheduler (uptime) second in `advance` and
    /// `advanceAsync`. Below 1, the wall clock runs slow, as when the two clocks drift apart
    /// or a timer's work reaches the engine queue late.
    var wallClockRate: Double = 1

    private final class WeakEngine {
        weak var engine: FriendFinderEngine?
        init(_ engine: FriendFinderEngine) { self.engine = engine }
    }

    private var engines: [WeakEngine] = []
    /// Nodes stay alive for the whole test, so an engine only goes away when a test releases it.
    private var nodes: [EngineNode] = []

    init(configuration: FriendFinderConfiguration = FriendFinderConfiguration()) {
        self.configuration = configuration
        self.internet = InMemoryInternet(clock: clock, scheduler: scheduler)
    }

    // MARK: Building

    func makeNode(
        _ name: String,
        displayName: String? = nil,
        authorization: LocationAuthorization = .whenInUse,
        battery: UInt8? = 80,
        store: InMemoryGroupStore = InMemoryGroupStore(),
        internet hasInternet: Bool = false,
        crowd hasCrowd: Bool = false,
        venue hasVenue: Bool = false,
        ranging: FakeRanging? = nil,
        configuration: FriendFinderConfiguration? = nil
    ) -> EngineNode {
        let node = EngineNode(
            link: network.makeNode(name: name),
            location: FakeLocationSource(authorization: authorization),
            store: store,
            environment: FakeAppEnvironment(battery: battery)
        )
        if hasInternet {
            node.internet = internet.client(name)
        }
        if hasCrowd {
            node.crowd = InMemoryCrowdService(clock: clock)
        }
        if hasVenue {
            node.venue = InMemoryVenueService(clock: clock)
        }
        node.configuration = configuration
        node.ranging = ranging
        nodes.append(node)
        rebuildEngine(node)
        if let displayName {
            node.engine.setDisplayName(displayName)
        }
        return node
    }

    /// Builds a new engine on the node's fakes (the previous one must be released first).
    func rebuildEngine(_ node: EngineNode) {
        var dependencies = FriendFinderEngine.Dependencies(
            link: node.link,
            location: node.location,
            store: node.store,
            environment: node.environment,
            clock: clock,
            scheduler: scheduler,
            internet: node.internet,
            crowd: node.crowd,
            ranging: node.ranging,
            venue: node.venue
        )
        let jitter = announcementJitter
        dependencies.announcementJitter = { jitter }
        let engine = FriendFinderEngine(
            configuration: node.configuration ?? configuration,
            dependencies: dependencies
        )
        network.addBarrier { [weak engine] in
            engine?.waitUntilIdle()
        }
        engines.append(WeakEngine(engine))
        node.engine = engine
    }

    /// A started engine with no group: it relays, and the test reads what others send it.
    func makeListener(_ name: String) async throws -> EngineNode {
        let node = makeNode(name)
        try await node.engine.start()
        settle()
        return node
    }

    /// `a` creates a group (as "Ana"), `b` joins from the QR text (as "Bogdan"); both start.
    func makeGroupPair(connect: Bool = true) async throws -> (EngineNode, EngineNode) {
        let a = makeNode("a", displayName: "Ana", battery: 87)
        let b = makeNode("b", displayName: "Bogdan", battery: 55)
        let invite = a.engine.createGroup()
        try b.engine.join(GroupInvite(qrPayload: invite.qrPayload))
        try await a.engine.start()
        try await b.engine.start()
        settle()
        if connect {
            network.connect(a.link, b.link)
            settle()
        }
        return (a, b)
    }

    // MARK: Driving

    /// Waits until every live engine (and its mesh) has handled everything queued.
    func fence() {
        for entry in engines {
            entry.engine?.waitUntilIdle()
        }
    }

    /// Delivers everything queued, without moving time.
    func settle() {
        fence()
        network.deliverAll()
        fence()
    }

    /// Moves the clock and the scheduler forward together.
    func advance(_ seconds: TimeInterval) {
        var remaining = seconds
        while remaining > 1e-9 {
            let delta = min(Self.step, remaining)
            clock.advance(by: delta * wallClockRate)
            scheduler.runDue(advancing: delta)
            settle()
            remaining -= delta
        }
    }

    /// `settle()`, then waits for every engine's internet courier, crowd reporter and venue sync to
    /// finish their calls, and
    /// again, until the hops that follow (a fetched frame ingested, a send it triggered,
    /// that send's upload) are done. Needed whenever a node has internet.
    func settleAsync() async {
        for _ in 0..<4 {
            settle()
            for entry in engines {
                await entry.engine?.waitUntilInternetIdle()
                await entry.engine?.waitUntilCrowdIdle()
                await entry.engine?.waitUntilVenueIdle()
            }
        }
        settle()
    }

    /// `advance(_:)` for runs with internet: settles the couriers after every step.
    func advanceAsync(_ seconds: TimeInterval) async {
        var remaining = seconds
        while remaining > 1e-9 {
            let delta = min(Self.step, remaining)
            clock.advance(by: delta * wallClockRate)
            scheduler.runDue(advancing: delta)
            await settleAsync()
            remaining -= delta
        }
    }

    /// Advances by `count` send intervals.
    func ticks(_ count: Int) {
        advance(configuration.bluetoothSendInterval * Double(count))
    }

    // MARK: Fixtures

    /// A fix at the current clock time (whole seconds, as on the wire).
    func fix(latitude: Double = 44.4267674, longitude: Double = 26.1025384, accuracy: Double = 12) -> LocationFix {
        let seconds = clock.now().timeIntervalSince1970.rounded(.down)
        return LocationFix(
            coordinate: Coordinate(latitude: latitude, longitude: longitude),
            accuracyMeters: accuracy,
            timestamp: Date(timeIntervalSince1970: seconds)
        )
    }

    /// Gives `node` a fix and waits for the engine to see it.
    func emitFix(_ fix: LocationFix, on node: EngineNode) {
        node.location.emit(.fix(fix))
        fence()
    }

    var nowMillis: UInt64 {
        UInt64(clock.now().timeIntervalSince1970 * 1000)
    }
}

extension InMemoryLinkLayer {
    /// Every frame this node sent on any of its links, decoded, `hello` excluded.
    func allSentGroupFrames(on links: [LinkID]) -> [MeshFrame] {
        links.flatMap { sentGroupFrames(on: $0) }
    }
}

/// Wire bytes of a quantised coordinate, as WIRE_FORMAT §5 encodes it.
func wireDegrees(_ degrees: Double) -> Data {
    let value = UInt32(bitPattern: Int32((degrees * 1e7).rounded()))
    return Data([UInt8(value >> 24), UInt8(truncatingIfNeeded: value >> 16), UInt8(truncatingIfNeeded: value >> 8), UInt8(truncatingIfNeeded: value)])
}

/// A sealed group frame built as another member would build it.
func sealedFrame(
    _ packet: GroupPacket,
    key: GroupKey,
    sentAtMillis: UInt64,
    sender: SessionID = SessionID(rawValue: 0x5e55_1011_0000_0001)
) throws -> MeshFrame {
    let plaintext = try packet.encoded()
    let header = MeshFrameHeader(
        type: packet.frameType,
        ttl: 7,
        sentAtMillis: sentAtMillis,
        payloadLength: UInt16(PacketSealer.payloadLength(plaintextCount: plaintext.count)),
        senderID: sender
    )
    return try PacketSealer.seal(plaintext, header: header, cipher: GroupCipher(key: key))
}
