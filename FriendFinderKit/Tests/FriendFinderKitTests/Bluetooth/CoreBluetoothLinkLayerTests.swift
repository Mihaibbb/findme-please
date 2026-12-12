import Foundation
import Testing
@testable import FriendFinderKit

/// Collects link events from any thread.
private final class EventLog: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [String] = []

    func append(_ event: LinkEvent) {
        let text: String
        switch event {
        case .opened(let link): text = "opened \(link)"
        case .closed(let link): text = "closed \(link)"
        case .received(let frame, let link): text = "received \(frame.count) from \(link)"
        case .availabilityChanged(let value): text = "availability \(value)"
        case .signal(let link, let rssi, _): text = "signal \(rssi) on \(link)"
        }
        lock.lock()
        stored.append(text)
        lock.unlock()
    }

    var events: [String] {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }
}

private struct Fixture {
    let queue = DispatchQueue(label: "app.findme.FriendFinderKit.bluetooth.test", qos: .userInitiated)
    let central: FakeBLERole
    let peripheral: FakeBLERole
    let environment = FakeAppEnvironment()
    let layer: CoreBluetoothLinkLayer
    let log = EventLog()

    init(start: Bool = true, refreshInterval: DispatchTimeInterval = .seconds(3600)) {
        central = FakeBLERole(role: .central, queue: queue)
        peripheral = FakeBLERole(role: .peripheral, queue: queue)
        layer = CoreBluetoothLinkLayer(
            roles: [central, peripheral],
            queue: queue,
            environment: environment,
            refreshInterval: refreshInterval
        )
        let log = log
        layer.setEventHandler { log.append($0) }
        if start { layer.start() }
    }

    /// Runs `body` on the Bluetooth queue, where the fakes live.
    func onQueue<T>(_ body: () -> T) -> T {
        queue.sync(execute: body)
    }

    func drain() {
        queue.sync {}
    }
}

private let c1 = LinkID(rawValue: "c:1")
private let c2 = LinkID(rawValue: "c:2")
private let p1 = LinkID(rawValue: "p:1")
private let p2 = LinkID(rawValue: "p:2")
private let frame = Data([0x01, 0x02, 0x03])

struct CoreBluetoothLinkLayerTests {
    // MARK: - Start and stop

    @Test
    func startStartsEveryRoleBeforeReturning() {
        let f = Fixture(start: false)
        f.layer.start()
        // No drain: start() is synchronous.
        #expect(f.onQueue { f.central.startCount } == 1)
        #expect(f.onQueue { f.peripheral.startCount } == 1)
    }

    @Test
    func secondStartIsANoOp() {
        let f = Fixture()
        f.layer.start()
        #expect(f.onQueue { f.central.calls } == [.start])
        #expect(f.onQueue { f.peripheral.calls } == [.start])
    }

    @Test
    func stopStopsEveryRoleAndStartAfterStopWorks() {
        let f = Fixture()
        f.layer.stop()
        #expect(f.onQueue { f.central.calls } == [.start, .stop])
        #expect(f.onQueue { f.peripheral.calls } == [.start, .stop])
        f.layer.stop()
        #expect(f.onQueue { f.central.stopCount } == 1)
        f.layer.start()
        #expect(f.onQueue { f.central.calls } == [.start, .stop, .start])
        #expect(f.onQueue { f.peripheral.calls } == [.start, .stop, .start])
    }

    @Test
    func startAndStopWorkFromTheBluetoothQueue() {
        let f = Fixture(start: false)
        f.onQueue { f.layer.start() }
        #expect(f.onQueue { f.central.startCount } == 1)
        f.onQueue { f.layer.stop() }
        #expect(f.onQueue { f.central.stopCount } == 1)
    }

    @Test
    func stopClosesLinksThroughTheRoles() {
        let f = Fixture()
        f.onQueue {
            f.central.open(c1)
            f.peripheral.open(p1)
        }
        f.layer.stop()
        #expect(f.layer.links().isEmpty)
        #expect(f.log.events == ["opened c:1", "opened p:1", "closed c:1", "closed p:1"])
    }

    // MARK: - Signal strength

    @Test
    func aSignalReadingOfAnOpenLinkIsPassedOnAndOneOfAClosedLinkIsNot() {
        let f = Fixture()
        f.onQueue {
            f.central.open(c1)
            f.central.emit(.signal(c1, rssi: -61, at: Date()))
            f.central.emit(.signal(c2, rssi: -70, at: Date()))
            f.central.close(c1)
            f.central.emit(.signal(c1, rssi: -64, at: Date()))
        }
        #expect(f.log.events == ["opened c:1", "signal -61 on c:1", "closed c:1"])
    }

    @Test
    func theLinksToReadOftenGoToEveryRole() {
        let f = Fixture()
        f.layer.setSignalPriority([c1])
        f.drain()
        #expect(f.onQueue { f.central.signalPriority } == [c1])
        #expect(f.onQueue { f.peripheral.signalPriority } == [c1])
    }

    @Test
    func aSignalIsReadEveryTwoSecondsOnPriorityLinksAndEveryTenOnOthers() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(BLECentralSignalPolicy.isDue(priority: true, lastReadAt: nil, now: now))
        #expect(!BLECentralSignalPolicy.isDue(priority: true, lastReadAt: now, now: now.addingTimeInterval(1)))
        #expect(BLECentralSignalPolicy.isDue(priority: true, lastReadAt: now, now: now.addingTimeInterval(1.95)))
        #expect(!BLECentralSignalPolicy.isDue(priority: false, lastReadAt: now, now: now.addingTimeInterval(5)))
        #expect(BLECentralSignalPolicy.isDue(priority: false, lastReadAt: now, now: now.addingTimeInterval(9.95)))
        // The wall clock went back: read at once.
        #expect(BLECentralSignalPolicy.isDue(priority: false, lastReadAt: now, now: now.addingTimeInterval(-100)))
    }

    @Test
    func onlyRealSignalStrengthsAreUsed() {
        #expect(BLECentralSignalPolicy.usableReading(-60) == -60)
        #expect(BLECentralSignalPolicy.usableReading(127) == nil)
        #expect(BLECentralSignalPolicy.usableReading(0) == nil)
        #expect(BLECentralSignalPolicy.usableReading(-128) == nil)
    }

    // MARK: - Target resolution

    private func fixtureWithFourLinks() -> Fixture {
        let f = Fixture()
        f.onQueue {
            f.central.open(c1)
            f.central.open(c2)
            f.peripheral.open(p1)
            f.peripheral.open(p2)
        }
        return f
    }

    private func sentLinks(_ f: Fixture) -> (central: [LinkID], peripheral: [LinkID]) {
        f.onQueue { (f.central.sent.map(\.link), f.peripheral.sent.map(\.link)) }
    }

    @Test
    func sendToAllReachesEveryLinkThroughItsOwnRole() {
        let f = fixtureWithFourLinks()
        f.layer.send(frame, to: .all)
        f.drain()
        let sent = sentLinks(f)
        #expect(sent.central == [c1, c2])
        #expect(sent.peripheral == [p1, p2])
        #expect(f.onQueue { f.central.sent.allSatisfy { $0.frame == frame } })
    }

    @Test
    func sendToAllExceptSkipsTheExcludedLinks() {
        let f = fixtureWithFourLinks()
        f.layer.send(frame, to: .allExcept([c1, p2]))
        f.drain()
        let sent = sentLinks(f)
        #expect(sent.central == [c2])
        #expect(sent.peripheral == [p1])
    }

    @Test
    func sendToOnlyReachesThatLink() {
        let f = fixtureWithFourLinks()
        f.layer.send(frame, to: .only(p2))
        f.drain()
        let sent = sentLinks(f)
        #expect(sent.central.isEmpty)
        #expect(sent.peripheral == [p2])
    }

    @Test
    func sendToAnUnknownLinkSendsNothing() {
        let f = fixtureWithFourLinks()
        f.layer.send(frame, to: .only(LinkID(rawValue: "c:unknown")))
        f.drain()
        let sent = sentLinks(f)
        #expect(sent.central.isEmpty)
        #expect(sent.peripheral.isEmpty)
    }

    @Test
    func sendSkipsClosedLinksAndSurvivesARefusingRole() {
        let f = fixtureWithFourLinks()
        f.onQueue {
            f.central.close(c2)
            f.peripheral.refusesSends = true
        }
        f.layer.send(frame, to: .all)
        f.drain()
        let sent = sentLinks(f)
        #expect(sent.central == [c1])
        #expect(sent.peripheral.isEmpty)
    }

    // MARK: - Events

    @Test
    func eventsAreForwardedInOrder() {
        let f = Fixture()
        f.onQueue {
            f.central.open(c1)
            f.central.emit(.received(Data([1]), from: c1))
            f.peripheral.open(p1)
            f.peripheral.emit(.received(Data([1, 2]), from: p1))
            f.central.emit(.received(Data([1, 2, 3]), from: c1))
            f.central.close(c1)
        }
        #expect(f.log.events == [
            "opened c:1",
            "received 1 from c:1",
            "opened p:1",
            "received 2 from p:1",
            "received 3 from c:1",
            "closed c:1"
        ])
    }

    // MARK: - Traffic

    @Test
    func aFrameReceivedOnEitherRoleIsReportedToEveryRole() {
        let f = Fixture()
        f.onQueue {
            f.central.open(c1)
            f.peripheral.open(p1)
        }
        #expect(f.onQueue { (f.central.trafficNotes, f.peripheral.trafficNotes) } == (0, 0))

        // Neighbours send on their central link, so most frames arrive on the
        // peripheral role: the central must hear about them too.
        f.onQueue { f.peripheral.emit(.received(frame, from: p1)) }
        #expect(f.onQueue { (f.central.trafficNotes, f.peripheral.trafficNotes) } == (1, 1))

        f.onQueue { f.central.emit(.received(frame, from: c1)) }
        #expect(f.onQueue { (f.central.trafficNotes, f.peripheral.trafficNotes) } == (2, 2))
    }

    @Test
    func aFrameHandedToARoleIsReportedToEveryRole() {
        let f = Fixture()
        f.onQueue { f.peripheral.open(p1) }
        f.layer.send(frame, to: .all)
        f.drain()
        #expect(f.onQueue { (f.central.trafficNotes, f.peripheral.trafficNotes) } == (1, 1))
    }

    @Test
    func noTrafficIsReportedWithoutAFrameMoving() {
        let f = Fixture()
        f.onQueue { f.central.emit(.received(frame, from: c1)) } // not open: dropped
        f.layer.send(frame, to: .all) // no open link
        f.drain()
        #expect(f.onQueue { (f.central.trafficNotes, f.peripheral.trafficNotes) } == (0, 0))
    }

    @Test
    func receivedOnAClosedLinkIsDropped() {
        let f = Fixture()
        f.onQueue {
            f.central.emit(.received(frame, from: c1))
            f.central.open(c1)
            f.central.close(c1)
            f.central.emit(.received(frame, from: c1))
            f.central.emit(.received(frame, from: c1))
        }
        #expect(f.log.events == ["opened c:1", "closed c:1"])
    }

    @Test
    func closedRemovesTheLinkFromLinks() {
        let f = Fixture()
        f.onQueue {
            f.central.open(c1)
            f.peripheral.open(p1)
        }
        #expect(f.layer.links().map(\.id) == [c1, p1])
        f.onQueue { f.central.close(c1) }
        #expect(f.layer.links().map(\.id) == [p1])
    }

    // MARK: - links()

    @Test
    func linksReflectRoleLinkInfos() {
        let f = Fixture()
        f.onQueue {
            f.central.open(c1, rssi: -60, writeLimit: 182)
            f.peripheral.open(p1, rssi: -75, writeLimit: 512)
        }
        #expect(f.layer.links() == [
            LinkInfo(id: c1, role: .central, rssi: -60, writeLimit: 182),
            LinkInfo(id: p1, role: .peripheral, rssi: -75, writeLimit: 512)
        ])
    }

    @Test
    func linksIsUpdatedBeforeTheOpenedEventIsDelivered() {
        let f = Fixture()
        let seen = EventLog()
        let layer = f.layer
        layer.setEventHandler { event in
            if case .opened(let link) = event, layer.links().contains(where: { $0.id == link }) {
                seen.append(event)
            }
        }
        f.onQueue { f.central.open(c1) }
        #expect(seen.events == ["opened c:1"])
    }

    @Test
    func linksAndAvailabilityAnswerWhileTheBluetoothQueueIsBusy() {
        let f = Fixture()
        f.onQueue {
            f.central.open(c1)
            f.central.setAvailability(.ready)
            f.peripheral.setAvailability(.ready)
        }
        let release = DispatchSemaphore(value: 0)
        let blocked = DispatchSemaphore(value: 0)
        f.queue.async {
            blocked.signal()
            release.wait()
        }
        blocked.wait()
        // The Bluetooth queue is now stuck until `release` is signalled.
        #expect(f.layer.links().map(\.id) == [c1])
        #expect(f.layer.availability == .ready)
        f.layer.send(frame, to: .all) // Must return without waiting.
        release.signal()
        f.drain()
        #expect(f.onQueue { f.central.sent.map(\.link) } == [c1])
    }

    // MARK: - Availability

    @Test(arguments: [
        ([LinkLayerAvailability.ready, .ready], LinkLayerAvailability.ready),
        ([.ready, .unknown], .unknown),
        ([.unknown, .unknown], .unknown),
        ([.ready, .poweredOff], .poweredOff),
        ([.poweredOff, .unsupported], .unsupported),
        ([.unsupported, .unauthorized], .unauthorized),
        ([.unauthorized, .ready], .unauthorized),
        ([.poweredOff, .unknown], .poweredOff),
        ([], .unknown)
    ])
    func availabilityMerge(_ values: [LinkLayerAvailability], _ expected: LinkLayerAvailability) {
        #expect(CoreBluetoothLinkLayer.merge(values) == expected)
    }

    @Test
    func availabilityChangedIsEmittedOnlyWhenTheMergedValueChanges() {
        let f = Fixture()
        #expect(f.layer.availability == .unknown)
        f.onQueue {
            f.central.setAvailability(.ready)        // ready + unknown = unknown
            f.peripheral.setAvailability(.ready)     // ready
            f.peripheral.setAvailability(.ready)     // still ready
            f.central.setAvailability(.poweredOff)   // poweredOff
            f.peripheral.setAvailability(.poweredOff) // still poweredOff
            f.peripheral.setAvailability(.unauthorized) // unauthorized
        }
        #expect(f.log.events == ["availability ready", "availability poweredOff", "availability unauthorized"])
        #expect(f.layer.availability == .unauthorized)
    }

    @Test
    func availabilitySetBeforeAClosedEventIsStillEmitted() {
        // The order a role uses when the radio turns off: property, then the
        // `.closed` events, then its own report.
        let f = Fixture()
        f.onQueue {
            f.central.setAvailability(.ready)
            f.peripheral.setAvailability(.ready)
            f.central.open(c1)
            f.central.availability = .poweredOff
            f.central.close(c1)
            f.central.emit(.availabilityChanged(.poweredOff))
        }
        #expect(f.log.events == [
            "availability ready",
            "opened c:1",
            "availability poweredOff",
            "closed c:1"
        ])
        #expect(f.layer.availability == .poweredOff)
    }

    @Test
    func availabilitySetBeforeAnOpenedEventIsEmittedBeforeIt() {
        let f = Fixture()
        f.onQueue {
            f.central.availability = .ready
            f.peripheral.availability = .ready
            f.central.open(c1)
            f.central.emit(.availabilityChanged(.ready))
            f.peripheral.emit(.availabilityChanged(.ready))
        }
        #expect(f.log.events == ["availability ready", "opened c:1"])
    }

    @Test
    func readyThenPoweredOffThenReadyEmitsThreeEvents() {
        let f = Fixture()
        f.onQueue {
            f.central.setAvailability(.ready)
            f.peripheral.setAvailability(.ready)
            f.central.setAvailability(.poweredOff)
            f.central.setAvailability(.ready)
        }
        #expect(f.log.events == ["availability ready", "availability poweredOff", "availability ready"])
        #expect(f.layer.availability == .ready)
    }

    @Test
    func twoRolesReportingTheSameChangeEmitItOnce() {
        let f = Fixture()
        f.onQueue {
            f.central.setAvailability(.ready)
            f.peripheral.setAvailability(.ready)
            // Both roles see the radio go off; each updates its property first.
            f.central.availability = .poweredOff
            f.peripheral.availability = .poweredOff
            f.central.emit(.availabilityChanged(.poweredOff))
            f.peripheral.emit(.availabilityChanged(.poweredOff))
        }
        #expect(f.log.events == ["availability ready", "availability poweredOff"])
    }

    @Test
    func refreshTimerAlonePicksUpAChangedRoleAvailability() {
        let f = Fixture(refreshInterval: .milliseconds(10))
        f.onQueue {
            // Changed silently: no role event.
            f.central.availability = .ready
            f.peripheral.availability = .ready
        }
        let deadline = Date().addingTimeInterval(10)
        while f.log.events.isEmpty, Date() < deadline {
            Thread.sleep(forTimeInterval: 0.005)
        }
        f.layer.stop() // Stops the timer, so the log cannot grow further.
        #expect(f.log.events == ["availability ready"])
        #expect(f.layer.availability == .ready)
    }

    @Test
    func stopReportsAvailabilityTheRolesChangedWhileStopping() {
        let f = Fixture()
        f.onQueue {
            f.central.setAvailability(.ready)
            f.peripheral.setAvailability(.ready)
            f.central.availability = .poweredOff
        }
        f.layer.stop()
        #expect(f.log.events == ["availability ready", "availability poweredOff"])
    }

    @Test
    func availabilityReadyBeforeStartIsReported() {
        let f = Fixture(start: false)
        f.onQueue {
            f.central.availability = .ready
            f.peripheral.availability = .ready
        }
        f.layer.start()
        #expect(f.layer.availability == .ready)
        #expect(f.log.events == ["availability ready"])
    }

    // MARK: - Lifecycle

    @Test
    func lifecycleEventsReachBothRoles() {
        let f = Fixture()
        f.environment.send(.didEnterBackground)
        f.environment.send(.didBecomeActive)
        f.drain()
        let expected: [FakeBLERole.Call] = [.start, .didEnterBackground, .didBecomeActive]
        #expect(f.onQueue { f.central.calls } == expected)
        #expect(f.onQueue { f.peripheral.calls } == expected)
    }

    // MARK: - Re-entrancy

    @Test
    func callingTheLayerFromTheEventHandlerDoesNotDeadlock() {
        let f = Fixture()
        let layer = f.layer
        let seen = EventLog()
        layer.setEventHandler { event in
            _ = layer.links()
            _ = layer.availability
            if case .received = event {
                layer.send(frame, to: .all)
            }
            seen.append(event)
        }
        f.onQueue {
            f.central.open(c1)
            f.central.setAvailability(.ready)
            f.central.emit(.received(frame, from: c1))
        }
        f.drain()
        #expect(seen.events == ["opened c:1", "received 3 from c:1"])
        #expect(f.onQueue { f.central.sent.map(\.link) } == [c1])
    }

    @Test
    func startAndStopFromTheEventHandlerDoNotDeadlock() {
        let f = Fixture()
        let layer = f.layer
        layer.setEventHandler { event in
            if case .opened = event {
                layer.stop()
                layer.start()
            }
        }
        f.onQueue { f.central.open(c1) }
        #expect(f.onQueue { f.central.calls } == [.start, .stop, .start])
    }

    // MARK: - SystemAppEnvironment

    @Test
    func systemAppEnvironmentOnMacOS() {
        #if os(macOS)
        let environment = SystemAppEnvironment()
        #expect(environment.batteryPercent() == nil)
        #expect(environment.isAppActive)
        environment.addLifecycleObserver { _ in }
        #expect(environment.isAppActive)
        #endif
    }

    @Test
    func systemAppEnvironmentCanBeCreatedOffTheMainThread() async {
        let active = await Task.detached { SystemAppEnvironment().isAppActive }.value
        #expect(active)
    }
}
