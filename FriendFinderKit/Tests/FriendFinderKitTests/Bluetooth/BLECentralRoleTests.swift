import Foundation
import Testing
@testable import FriendFinderKit

/// What can be checked without a live `CBCentralManager`: `start()` is never
/// called here, because creating a manager in a test process needs Bluetooth
/// permission. Everything below runs on the role's queue, as the protocol requires.
struct BLECentralRoleTests {
    private final class EventLog: @unchecked Sendable {
        var events: [BLERoleEvent] = []
    }

    private func makeRole() -> (BLECentralRole, DispatchQueue, BLEEngineManualScheduler, EventLog) {
        let queue = DispatchQueue(label: "test.ble.central")
        let scheduler = BLEEngineManualScheduler()
        let role = BLECentralRole(queue: queue, scheduler: scheduler)
        let log = EventLog()
        queue.sync { role.onEvent = { log.events.append($0) } }
        return (role, queue, scheduler, log)
    }

    @Test func isTheCentralRoleWithUnknownAvailabilityBeforeStart() {
        let (role, queue, scheduler, log) = makeRole()
        queue.sync {
            #expect(role.role == .central)
            #expect(role.availability == .unknown)
            #expect(role.linkInfos().isEmpty)
            #expect(role.centralManager == nil)
        }
        #expect(scheduler.pendingCount == 0)
        #expect(log.events.isEmpty)
    }

    @Test func sendFailsWhenTheLinkIsNotOpen() {
        let (role, queue, _, log) = makeRole()
        let frame = Data(repeating: 0x01, count: 40)
        queue.sync {
            #expect(!role.send(frame, to: BLECentralLinkIDs.linkID(forPeripheralID: "6F1A2B3C-0000-4000-8000-00000000ABCD")))
            #expect(!role.send(frame, to: LinkID(rawValue: "p:6F1A2B3C-0000-4000-8000-00000000ABCD")))
        }
        #expect(log.events.isEmpty)
    }

    @Test func stopBeforeStartEmitsNothing() {
        let (role, queue, scheduler, log) = makeRole()
        queue.sync {
            role.stop()
            role.appDidEnterBackground()
            role.appDidBecomeActive()
        }
        #expect(log.events.isEmpty)
        #expect(scheduler.pendingCount == 0)
    }
}
