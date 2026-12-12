import Foundation
@testable import FriendFinderKit

/// A `BLERole` driven by the test. Like a real role it must be used only on its
/// queue: call its methods inside `queue.sync { }`. Every method checks that.
final class FakeBLERole: BLERole, @unchecked Sendable {
    enum Call: Equatable {
        case start
        case stop
        case didEnterBackground
        case didBecomeActive
    }

    struct SentFrame: Equatable {
        let frame: Data
        let link: LinkID
    }

    let role: LinkRole
    private let queue: DispatchQueue

    var onEvent: ((BLERoleEvent) -> Void)?
    private(set) var calls: [Call] = []
    private(set) var sent: [SentFrame] = []
    /// How many times the facade reported traffic with `noteTraffic()`.
    private(set) var trafficNotes = 0
    var refusesSends = false
    /// The links the facade asked this role to read often, last call.
    private(set) var signalPriority: Set<LinkID> = []
    var availability: LinkLayerAvailability = .unknown
    /// What `linkInfos()` returns.
    var infos: [LinkInfo] = []

    init(role: LinkRole, queue: DispatchQueue) {
        self.role = role
        self.queue = queue
    }

    var startCount: Int { calls.filter { $0 == .start }.count }
    var stopCount: Int { calls.filter { $0 == .stop }.count }

    // MARK: Test drivers

    func emit(_ event: BLERoleEvent) {
        dispatchPrecondition(condition: .onQueue(queue))
        onEvent?(event)
    }

    /// Adds the link to `linkInfos()` and emits `.opened`.
    func open(_ link: LinkID, rssi: Int? = nil, writeLimit: Int? = nil) {
        infos.append(LinkInfo(id: link, role: role, rssi: rssi, writeLimit: writeLimit))
        emit(.opened(link))
    }

    /// Removes the link from `linkInfos()` and emits `.closed`.
    func close(_ link: LinkID) {
        infos.removeAll { $0.id == link }
        emit(.closed(link))
    }

    /// Sets the availability and emits it.
    func setAvailability(_ value: LinkLayerAvailability) {
        availability = value
        emit(.availabilityChanged(value))
    }

    // MARK: BLERole

    func setSignalPriority(_ links: Set<LinkID>) {
        dispatchPrecondition(condition: .onQueue(queue))
        signalPriority = links
    }

    func start() {
        dispatchPrecondition(condition: .onQueue(queue))
        calls.append(.start)
    }

    func stop() {
        dispatchPrecondition(condition: .onQueue(queue))
        calls.append(.stop)
        for info in infos {
            close(info.id)
        }
    }

    func send(_ frame: Data, to link: LinkID) -> Bool {
        dispatchPrecondition(condition: .onQueue(queue))
        guard !refusesSends, infos.contains(where: { $0.id == link }) else { return false }
        sent.append(SentFrame(frame: frame, link: link))
        return true
    }

    func linkInfos() -> [LinkInfo] {
        dispatchPrecondition(condition: .onQueue(queue))
        return infos
    }

    func appDidEnterBackground() {
        dispatchPrecondition(condition: .onQueue(queue))
        calls.append(.didEnterBackground)
    }

    func appDidBecomeActive() {
        dispatchPrecondition(condition: .onQueue(queue))
        calls.append(.didBecomeActive)
    }

    func noteTraffic() {
        dispatchPrecondition(condition: .onQueue(queue))
        trafficNotes += 1
    }
}
