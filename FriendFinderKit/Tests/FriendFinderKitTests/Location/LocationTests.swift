import CoreLocation
import Foundation
import Testing
@testable import FriendFinderKit

struct LocationDecisionTests {
    @Test func authorizationMapping() {
        var cases: [(CLAuthorizationStatus, LocationAuthorization)] = [
            (.notDetermined, .notDetermined),
            (.restricted, .restricted),
            (.denied, .denied),
            (.authorizedAlways, .always)
        ]
        #if os(iOS)
        cases.append((.authorizedWhenInUse, .whenInUse))
        #endif
        for (status, expected) in cases {
            #expect(CoreLocationSource.authorization(for: status) == expected)
        }
    }

    @Test func fixFilter() {
        let clock = ManualWallClock()
        let now = clock.now()
        func ok(_ accuracy: Double, age: TimeInterval) -> Bool {
            CoreLocationSource.shouldDeliver(horizontalAccuracy: accuracy,
                                             timestamp: now.addingTimeInterval(-age), now: now)
        }
        #expect(!ok(-1, age: 0))
        #expect(!ok(10, age: 31))
        #expect(ok(10, age: 29))
        #expect(ok(500, age: 1))
        #expect(ok(10, age: -2))
    }

    @Test func headingSelection() {
        #expect(CoreLocationSource.selectHeading(trueHeading: 90, magneticHeading: 80, accuracy: 5) == 90)
        #expect(CoreLocationSource.selectHeading(trueHeading: -1, magneticHeading: 80, accuracy: 5) == 80)
        #expect(CoreLocationSource.selectHeading(trueHeading: 90, magneticHeading: 80, accuracy: -1) == nil)
        #expect(CoreLocationSource.selectHeading(trueHeading: 360, magneticHeading: 80, accuracy: 5) == 0)
        #expect(CoreLocationSource.selectHeading(trueHeading: -1, magneticHeading: -1, accuracy: 5) == nil)
    }
}

struct FakeLocationSourceTests {
    private final class Box: @unchecked Sendable {
        private let lock = NSLock()
        private var items: [LocationEvent] = []
        func add(_ e: LocationEvent) { lock.lock(); items.append(e); lock.unlock() }
        var all: [LocationEvent] { lock.lock(); defer { lock.unlock() }; return items }
    }

    private func fix(_ lat: Double) -> LocationFix {
        LocationFix(coordinate: Coordinate(latitude: lat, longitude: 0),
                    accuracyMeters: 5, timestamp: Date(timeIntervalSince1970: 0))
    }

    @Test func eventsArriveInOrderAndLastFixFollows() {
        let source = FakeLocationSource()
        let box = Box()
        source.setEventHandler { box.add($0) }
        #expect(source.lastFix == nil)
        let events: [LocationEvent] = [.fix(fix(1)), .heading(10), .authorization(.always), .fix(fix(2))]
        events.forEach(source.emit)
        #expect(box.all == events)
        #expect(source.lastFix == fix(2))
        #expect(source.authorization == .always)
    }

    @Test func countersAndAuthorization() {
        let source = FakeLocationSource(authorization: .denied)
        #expect(source.authorization == .denied)
        source.requestAuthorization()
        source.start()
        source.start()
        source.stop()
        source.setAuthorization(.whenInUse)
        #expect(source.requestAuthorizationCount == 1)
        #expect(source.startCount == 2)
        #expect(source.stopCount == 1)
        #expect(source.authorization == .whenInUse)
    }
}
