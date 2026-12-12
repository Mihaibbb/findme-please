import Foundation
import Testing
@testable import FriendFinderKit

/// What can be checked without a `CBPeripheralManager`: these tests never call
/// `start()`, which would create one (and need Bluetooth permission).
struct BLEPeripheralRoleTests {
    private let queue = DispatchQueue(label: "test.ble.peripheral")

    @Test
    func freshRoleIsAPeripheralWithNoLinks() {
        let role = BLEPeripheralRole(queue: queue, scheduler: BLEEngineManualScheduler())

        queue.sync {
            #expect(role.role == .peripheral)
            #expect(role.availability == .unknown)
            #expect(role.linkInfos().isEmpty)
        }
    }

    @Test
    func sendBeforeStartIsRefused() {
        let role = BLEPeripheralRole(queue: queue, scheduler: BLEEngineManualScheduler())
        let link = BLEPeripheralRole.linkID(forCentral: UUID())

        let accepted = queue.sync { role.send(Data(count: 40), to: link) }

        #expect(!accepted)
    }

    @Test
    func stopBeforeStartEmitsNothing() {
        let role = BLEPeripheralRole(queue: queue, scheduler: BLEEngineManualScheduler())
        let events = EventLog()
        role.onEvent = { events.append($0) }

        queue.sync {
            role.stop()
            role.appDidEnterBackground()
            role.appDidBecomeActive()
        }

        #expect(events.count == 0)
    }

    @Test
    func initActivatesTheSchedulerWithoutSchedulingWork() {
        let scheduler = BLEEngineManualScheduler()
        _ = BLEPeripheralRole(queue: queue, scheduler: scheduler)

        // Maintenance is scheduled by start(), not init.
        #expect(scheduler.pendingCount == 0)
    }
}

private final class EventLog: @unchecked Sendable {
    private let lock = NSLock()
    private var events: [BLERoleEvent] = []

    func append(_ event: BLERoleEvent) {
        lock.withLock { events.append(event) }
    }

    var count: Int { lock.withLock { events.count } }
}
