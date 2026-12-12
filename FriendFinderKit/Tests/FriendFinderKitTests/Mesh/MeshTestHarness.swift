import Foundation
@testable import FriendFinderKit

/// Records what a `MeshRelay` hands upward.
final class MeshRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var storedFrames: [ReceivedFrame] = []
    private var storedChanges: [NeighbourChange] = []

    var frames: [ReceivedFrame] {
        lock.lock()
        defer { lock.unlock() }
        return storedFrames
    }

    var neighbourChanges: [NeighbourChange] {
        lock.lock()
        defer { lock.unlock() }
        return storedChanges
    }

    func record(_ frame: ReceivedFrame) {
        lock.lock()
        storedFrames.append(frame)
        lock.unlock()
    }

    func record(_ change: NeighbourChange) {
        lock.lock()
        storedChanges.append(change)
        lock.unlock()
    }
}

struct MeshTestNode {
    let link: InMemoryLinkLayer
    let relay: MeshRelay
    let recorder: MeshRecorder

    var name: String { link.name }
}

/// One fake network, one manual scheduler and one manual wall clock shared by all nodes.
final class MeshHarness {
    let network = InMemoryLinkNetwork()
    let scheduler = ManualMeshScheduler()
    let clock = ManualWallClock()

    /// A started `MeshRelay` on a new node.
    func makeRelay(_ name: String, config: MeshConfig = .standard) -> MeshTestNode {
        let link = network.makeNode(name: name)
        let relay = MeshRelay(link: link, clock: clock, scheduler: scheduler, config: config)
        let recorder = MeshRecorder()
        relay.setFrameHandler { recorder.record($0) }
        relay.setNeighbourHandler { recorder.record($0) }
        network.addBarrier { relay.waitUntilIdle() }
        relay.start()
        return MeshTestNode(link: link, relay: relay, recorder: recorder)
    }

    /// A started node with no mesh on top: the test writes raw bytes with it.
    func makeRawNode(_ name: String) -> InMemoryLinkLayer {
        let node = network.makeNode(name: name)
        node.setEventHandler { _ in }
        node.start()
        return node
    }

    /// Delivers everything, then runs scheduled relays one at a time in due order,
    /// delivering after each, until nothing is left.
    func settle() {
        network.deliverAll()
        while scheduler.runNext() {
            network.deliverAll()
        }
    }

    var nowMillis: UInt64 {
        UInt64(clock.now().timeIntervalSince1970 * 1000)
    }

    /// A group frame (tag + fake sealed box) as another phone would build it.
    func groupFrame(
        from sender: SessionID,
        type: MeshFrameType = .position,
        ttl: UInt8 = 7,
        sentAtMillis: UInt64? = nil,
        sealedBoxSize: Int = 52,
        tag: GroupTag = GroupTag(rawValue: 0x7a67_0000_0000_0001),
        fill: UInt8 = 0xab
    ) -> MeshFrame {
        let payload = tag.bytes + Data(repeating: fill, count: sealedBoxSize)
        let header = MeshFrameHeader(
            type: type,
            ttl: ttl,
            sentAtMillis: sentAtMillis ?? nowMillis,
            payloadLength: UInt16(payload.count),
            senderID: sender
        )
        return MeshFrame(header: header, payload: payload)
    }

    /// `count` distinct group frames sent now, one per sender, senders numbered from `firstSender`.
    func distinctGroupFrames(_ count: Int, firstSender: UInt64) -> [MeshFrame] {
        (0..<count).map { groupFrame(from: SessionID(rawValue: firstSender + UInt64($0))) }
    }

    func helloFrame(from sender: SessionID) -> MeshFrame {
        MeshFrame(
            header: MeshFrameHeader(type: .hello, ttl: 0, sentAtMillis: nowMillis, payloadLength: 0, senderID: sender),
            payload: Data()
        )
    }
}

extension InMemoryLinkLayer {
    /// Decoded frames this node sent on `link`, `hello` excluded.
    func sentGroupFrames(on link: LinkID) -> [MeshFrame] {
        sentFrames(on: link).compactMap { try? MeshFrame(decoding: $0) }.filter { $0.header.type.isGroupFrame }
    }

    func sentAnnouncementFrames(on link: LinkID) -> [MeshFrame] {
        sentFrames(on: link).compactMap { try? MeshFrame(decoding: $0) }.filter { $0.header.type == .announcement }
    }

    func sentHellos(on link: LinkID) -> [MeshFrame] {
        sentFrames(on: link).compactMap { try? MeshFrame(decoding: $0) }.filter { $0.header.type == .hello }
    }
}
