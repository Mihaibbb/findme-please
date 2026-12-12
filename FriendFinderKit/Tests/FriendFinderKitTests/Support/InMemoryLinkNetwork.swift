import Foundation
@testable import FriendFinderKit

/// A fake Bluetooth network for tests: nodes are `InMemoryLinkLayer`s, links are
/// opened and closed by the test, and nothing moves until the test calls `deliverAll()`.
///
/// Usage:
/// ```
/// let network = InMemoryLinkNetwork()
/// let a = network.makeNode(name: "a"), b = network.makeNode(name: "b")
/// // give each node to a consumer (e.g. MeshRelay), start them, then:
/// network.connect(a, b)            // queues .opened on both sides
/// network.deliverAll()             // delivers queued events and frames until quiet
/// ```
///
/// Rules:
/// - Every event (`.opened`, `.closed`, `.received`, `.availabilityChanged`) is queued
///   and delivered FIFO by `deliverAll()`, one at a time, on the calling thread.
/// - Events for a node that is not started, or has no handler, are dropped.
///   A frame queued on a link that has closed since is dropped.
/// - Each side of a link has its own `LinkID`. The first link between two nodes makes
///   the first node `.central`; an additional link swaps the roles (like BLE dual role).
/// - Stopping a node closes all its links (the peers get `.closed`).
/// - A consumer that hops onto its own queue registers a barrier with `addBarrier`;
///   barriers run after every delivered event, so delivery stays deterministic.
final class InMemoryLinkNetwork: @unchecked Sendable {
    private struct Endpoint {
        let node: InMemoryLinkLayer
        let id: LinkID
        let role: LinkRole
    }

    private struct Link {
        let key: Int
        let first: Endpoint
        let second: Endpoint
        var isOpen = true

        func endpoint(of node: InMemoryLinkLayer) -> Endpoint? {
            if first.node === node { return first }
            if second.node === node { return second }
            return nil
        }

        func peer(of node: InMemoryLinkLayer) -> Endpoint? {
            if first.node === node { return second }
            if second.node === node { return first }
            return nil
        }
    }

    private enum Delivery {
        case event(LinkEvent, to: InMemoryLinkLayer)
        case frame(Data, linkKey: Int, to: InMemoryLinkLayer, on: LinkID)
    }

    private let lock = NSLock()
    private var links: [Link] = []
    private var pending: [Delivery] = []
    private var sentByLink: [LinkID: [Data]] = [:]
    private var barriers: [@Sendable () -> Void] = []
    private var nodeCount = 0

    init() {}

    // MARK: - Test API

    func makeNode(name: String? = nil) -> InMemoryLinkLayer {
        let resolvedName: String = locked {
            nodeCount += 1
            return name ?? "node\(nodeCount)"
        }
        return InMemoryLinkLayer(name: resolvedName, network: self)
    }

    /// Opens a link between `a` and `b` and queues `.opened` on both sides.
    /// If they are already linked, returns that link unless `additionalLink` is true,
    /// which opens one more. Returns the link's ID as `a` sees it and as `b` sees it.
    @discardableResult
    func connect(_ a: InMemoryLinkLayer, _ b: InMemoryLinkLayer, additionalLink: Bool = false) -> (onA: LinkID, onB: LinkID) {
        precondition(a !== b, "a node cannot link to itself")
        return locked {
            let existing = links.filter { $0.isOpen && $0.endpoint(of: a) != nil && $0.endpoint(of: b) != nil }
            if !additionalLink, let link = existing.first {
                return (link.endpoint(of: a)!.id, link.endpoint(of: b)!.id)
            }
            let key = links.count + 1
            let aIsCentral = existing.count % 2 == 0
            let onA = Endpoint(node: a, id: LinkID(rawValue: "\(a.name)->\(b.name)#\(key)"), role: aIsCentral ? .central : .peripheral)
            let onB = Endpoint(node: b, id: LinkID(rawValue: "\(b.name)->\(a.name)#\(key)"), role: aIsCentral ? .peripheral : .central)
            links.append(Link(key: key, first: onA, second: onB))
            pending.append(.event(.opened(onA.id), to: a))
            pending.append(.event(.opened(onB.id), to: b))
            return (onA.id, onB.id)
        }
    }

    /// Closes every open link between `a` and `b` and queues `.closed` on both sides.
    func disconnect(_ a: InMemoryLinkLayer, _ b: InMemoryLinkLayer) {
        locked {
            for index in links.indices where links[index].isOpen {
                guard let onA = links[index].endpoint(of: a), let onB = links[index].endpoint(of: b) else { continue }
                links[index].isOpen = false
                pending.append(.event(.closed(onA.id), to: a))
                pending.append(.event(.closed(onB.id), to: b))
            }
        }
    }

    /// Runs `barrier` after every delivered event.
    func addBarrier(_ barrier: @escaping @Sendable () -> Void) {
        locked { barriers.append(barrier) }
    }

    /// Delivers queued events and frames, including those queued while delivering, until none is left.
    func deliverAll() {
        var iterations = 0
        while let (handler, event) = popDeliverable() {
            iterations += 1
            precondition(iterations < 1_000_000, "InMemoryLinkNetwork.deliverAll does not settle")
            if let handler, let event {
                handler(event)
                for barrier in locked({ barriers }) {
                    barrier()
                }
            }
        }
    }

    /// Events and frames queued and not yet delivered.
    var pendingCount: Int {
        locked { pending.count }
    }

    // MARK: - Called by InMemoryLinkLayer

    fileprivate func send(_ frame: Data, from node: InMemoryLinkLayer, to target: LinkTarget) {
        locked {
            guard node.isStartedLocked else { return }
            for link in links where link.isOpen {
                guard let mine = link.endpoint(of: node), let peer = link.peer(of: node),
                      target.includes(mine.id) else { continue }
                sentByLink[mine.id, default: []].append(frame)
                pending.append(.frame(frame, linkKey: link.key, to: peer.node, on: peer.id))
            }
        }
    }

    fileprivate func linkInfos(of node: InMemoryLinkLayer) -> [LinkInfo] {
        locked {
            links.filter(\.isOpen).compactMap { link in
                link.endpoint(of: node).map { LinkInfo(id: $0.id, role: $0.role, rssi: nil, writeLimit: nil) }
            }
        }
    }

    fileprivate func linkIDs(from node: InMemoryLinkLayer, to other: InMemoryLinkLayer) -> [LinkID] {
        locked {
            links.filter { $0.isOpen && $0.peer(of: node)?.node === other }.compactMap { $0.endpoint(of: node)?.id }
        }
    }

    fileprivate func sentFrames(on link: LinkID) -> [Data] {
        locked { sentByLink[link] ?? [] }
    }

    fileprivate func totalSent(by node: InMemoryLinkLayer) -> Int {
        locked {
            links.compactMap { $0.endpoint(of: node).map { sentByLink[$0.id]?.count ?? 0 } }.reduce(0, +)
        }
    }

    fileprivate func enqueue(_ event: LinkEvent, to node: InMemoryLinkLayer) {
        locked { pending.append(.event(event, to: node)) }
    }

    /// Closes every open link of `node`; the peers get `.closed`.
    fileprivate func closeLinks(of node: InMemoryLinkLayer) {
        locked {
            for index in links.indices where links[index].isOpen {
                guard let peer = links[index].peer(of: node) else { continue }
                links[index].isOpen = false
                pending.append(.event(.closed(peer.id), to: peer.node))
            }
        }
    }

    fileprivate func withLock<T>(_ body: () -> T) -> T {
        locked(body)
    }

    // MARK: - Private

    /// Pops the next delivery. Returns `(nil, nil)` for one that must be dropped, `nil` when empty.
    private func popDeliverable() -> ((@Sendable (LinkEvent) -> Void)?, LinkEvent?)? {
        locked {
            guard !pending.isEmpty else { return nil }
            let next = pending.removeFirst()
            switch next {
            case .event(let event, let node):
                guard node.isStartedLocked, let handler = node.handlerLocked else { return (nil, nil) }
                return (handler, event)
            case .frame(let data, let key, let node, let linkID):
                guard links.contains(where: { $0.key == key && $0.isOpen }),
                      node.isStartedLocked, let handler = node.handlerLocked else { return (nil, nil) }
                return (handler, .received(data, from: linkID))
            }
        }
    }

    private func locked<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }
}

/// One phone's side of the fake network. Its state is guarded by the network's lock.
final class InMemoryLinkLayer: LinkLayer, @unchecked Sendable {
    let name: String
    private let network: InMemoryLinkNetwork
    private var handler: (@Sendable (LinkEvent) -> Void)?
    private var started = false
    private var currentAvailability: LinkLayerAvailability = .unknown
    private var priorityHistory: [Set<LinkID>] = []

    fileprivate init(name: String, network: InMemoryLinkNetwork) {
        self.name = name
        self.network = network
    }

    fileprivate var isStartedLocked: Bool { started }
    fileprivate var handlerLocked: (@Sendable (LinkEvent) -> Void)? { handler }

    // MARK: LinkLayer

    func setEventHandler(_ handler: @escaping @Sendable (LinkEvent) -> Void) {
        network.withLock { self.handler = handler }
    }

    /// Marks the node started and queues `.availabilityChanged(.ready)`.
    func start() {
        let changed: Bool = network.withLock {
            guard !started else { return false }
            started = true
            currentAvailability = .ready
            return true
        }
        if changed {
            network.enqueue(.availabilityChanged(.ready), to: self)
        }
    }

    /// Closes all this node's links and stops delivering to it.
    func stop() {
        let changed: Bool = network.withLock {
            guard started else { return false }
            started = false
            currentAvailability = .poweredOff
            return true
        }
        if changed {
            network.closeLinks(of: self)
        }
    }

    func send(_ frame: Data, to target: LinkTarget) {
        network.send(frame, from: self, to: target)
    }

    func links() -> [LinkInfo] {
        network.linkInfos(of: self)
    }

    var availability: LinkLayerAvailability {
        network.withLock { currentAvailability }
    }

    func setSignalPriority(_ links: Set<LinkID>) {
        network.withLock { priorityHistory.append(links) }
    }

    // MARK: Test API

    /// Every set of links the consumer asked to have read often, oldest first.
    var signalPriorityHistory: [Set<LinkID>] {
        network.withLock { priorityHistory }
    }

    /// Queues a signal strength reading (dBm) of `link`, as the central side of a link gives.
    func emitSignal(_ link: LinkID, rssi: Int) {
        network.enqueue(.signal(link, rssi: rssi, at: Date()), to: self)
    }

    /// Changes availability and queues `.availabilityChanged`.
    func setAvailability(_ availability: LinkLayerAvailability) {
        network.withLock { currentAvailability = availability }
        network.enqueue(.availabilityChanged(availability), to: self)
    }

    /// This node's IDs for its open links to `other`, oldest first.
    func linkIDs(to other: InMemoryLinkLayer) -> [LinkID] {
        network.linkIDs(from: self, to: other)
    }

    /// Frames this node sent on `link`, oldest first (kept after the link closes).
    func sentFrames(on link: LinkID) -> [Data] {
        network.sentFrames(on: link)
    }

    func sentCount(on link: LinkID) -> Int {
        sentFrames(on: link).count
    }

    /// Frames this node sent, summed over all its links, open or closed.
    var totalSentCount: Int {
        network.totalSent(by: self)
    }
}
