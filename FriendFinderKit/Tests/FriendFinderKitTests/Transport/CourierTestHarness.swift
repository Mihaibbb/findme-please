import Foundation
@testable import FriendFinderKit

/// Builds group frames with opaque payloads (a tag, then pseudo-random "sealed" bytes).
enum CourierFixture {
    static let groupA = GroupTag(rawValue: 0x607b_c2a0_93c8_3ad6)
    static let groupB = GroupTag(rawValue: 0x1122_3344_5566_7788)
    static let senderA = SessionID(rawValue: 0xa1a2_a3a4_a5a6_a7a8)
    static let senderB = SessionID(rawValue: 0xb1b2_b3b4_b5b6_b7b8)

    /// The bytes a group frame of `type` carries after its tag (WIRE_FORMAT §2 sizes).
    static func sealedSize(for type: MeshFrameType) -> Int {
        switch type {
        case .hello: return 0
        case .position: return 52
        case .profile: return 48
        case .ping: return 45
        case .meetingPoint: return 56
        case .precision: return 60
        case .seek: return 38
        case .precision: return 80
        case .announcement: return 0
        }
    }

    static func frame(
        _ type: MeshFrameType = .position,
        group: GroupTag = groupA,
        sender: SessionID = senderA,
        sentAt: Date,
        seed: UInt8 = 0,
        ttl: UInt8 = 7
    ) -> MeshFrame {
        var payload = Data()
        if type != .hello {
            payload.append(group.bytes)
            payload.append(contentsOf: (0..<sealedSize(for: type)).map { UInt8(truncatingIfNeeded: Int($0) &* 31 &+ Int(seed) &* 17 &+ 5) })
        }
        return MeshFrame(
            header: MeshFrameHeader(
                type: type,
                ttl: type == .hello ? 0 : ttl,
                sentAtMillis: UInt64((sentAt.timeIntervalSince1970 * 1000).rounded()),
                payloadLength: UInt16(payload.count),
                senderID: sender
            ),
            payload: payload
        )
    }

    /// `frame` as it comes back from the internet: `ttl` 0.
    static func fetched(_ frame: MeshFrame) -> MeshFrame {
        var copy = frame
        copy.header.ttl = 0
        return copy
    }
}

/// Records what a courier hands to its handlers.
final class CourierRecorder: @unchecked Sendable {
    struct Delivery: Equatable {
        let frame: MeshFrame
        let source: Source
        let fetchedAt: Date
    }

    private let lock = NSLock()
    private var storedDeliveries: [Delivery] = []
    private var storedStatuses: [InternetCourierStatus] = []

    var deliveries: [Delivery] {
        lock.lock()
        defer { lock.unlock() }
        return storedDeliveries
    }

    var statuses: [InternetCourierStatus] {
        lock.lock()
        defer { lock.unlock() }
        return storedStatuses
    }

    func record(_ frame: MeshFrame, _ source: Source, _ date: Date) {
        lock.lock()
        storedDeliveries.append(Delivery(frame: frame, source: source, fetchedAt: date))
        lock.unlock()
    }

    func record(_ status: InternetCourierStatus) {
        lock.lock()
        storedStatuses.append(status)
        lock.unlock()
    }
}

struct CourierNode {
    let courier: InternetCourier
    let client: InMemoryInternet.Client
    let recorder: CourierRecorder

    var status: InternetCourierStatus { courier.status() }
    var counters: InternetCourierCounters { courier.status().counters }
}

/// Couriers sharing one manual clock, one manual scheduler and one in-memory internet.
/// The clock and the scheduler move together, one second at a time, and every courier is
/// left idle after each second, so runs are deterministic.
final class CourierWorld {
    let clock = ManualWallClock()
    let scheduler = ManualMeshScheduler()
    let internet: InMemoryInternet
    private(set) var nodes: [CourierNode] = []

    init() {
        internet = InMemoryInternet(clock: clock, scheduler: scheduler)
    }

    var now: Date { clock.now() }

    /// A started courier, in `group` when one is given (which fetches at once).
    func node(
        _ name: String,
        group: GroupTag? = nil,
        config: InternetCourierConfig = .standard,
        start: Bool = true
    ) async -> CourierNode {
        let client = internet.client(name)
        let courier = InternetCourier(transport: client, clock: clock, scheduler: scheduler, config: config)
        let recorder = CourierRecorder()
        courier.setPacketHandler { frame, source, date in recorder.record(frame, source, date) }
        courier.setStatusHandler { status in recorder.record(status) }
        let node = CourierNode(courier: courier, client: client, recorder: recorder)
        nodes.append(node)
        if start { courier.start() }
        courier.setGroup(group)
        await courier.waitUntilIdle()
        return node
    }

    /// Waits until no courier has a transport call running.
    func settle() async {
        for node in nodes {
            await node.courier.waitUntilIdle()
        }
    }

    /// Moves clock and scheduler forward `seconds` (whole seconds), settling after each one.
    /// Only for runs without latency: a parked call never settles.
    func advance(_ seconds: Int) async {
        for _ in 0..<seconds {
            clock.advance(by: 1)
            scheduler.runDue(advancing: 1)
            await settle()
        }
    }

    /// Moves clock and scheduler forward one second without waiting for transport calls;
    /// `status()` is a barrier for the couriers' queues.
    func tick() {
        clock.advance(by: 1)
        scheduler.runDue(advancing: 1)
        for node in nodes { _ = node.courier.status() }
    }
}
