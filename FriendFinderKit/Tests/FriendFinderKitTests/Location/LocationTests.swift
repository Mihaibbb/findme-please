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

    @Test func headingReadingMapping() {
        #expect(CoreLocationSource.headingReading(trueHeading: 90, magneticHeading: 80, accuracy: 12)
                == HeadingReading(degrees: 90, accuracyDegrees: 12))
        #expect(CoreLocationSource.headingReading(trueHeading: -1, magneticHeading: 359.5, accuracy: 0)
                == HeadingReading(degrees: 359.5, accuracyDegrees: 0))
        #expect(CoreLocationSource.headingReading(trueHeading: 90, magneticHeading: 80, accuracy: -1) == nil)
        #expect(CoreLocationSource.headingReading(trueHeading: 720, magneticHeading: 80, accuracy: 3)?.degrees == 0)
    }

    @Test func headingSelection() {
        #expect(CoreLocationSource.selectHeading(trueHeading: 90, magneticHeading: 80, accuracy: 5) == 90)
        #expect(CoreLocationSource.selectHeading(trueHeading: -1, magneticHeading: 80, accuracy: 5) == 80)
        #expect(CoreLocationSource.selectHeading(trueHeading: 90, magneticHeading: 80, accuracy: -1) == nil)
        #expect(CoreLocationSource.selectHeading(trueHeading: 360, magneticHeading: 80, accuracy: 5) == 0)
        #expect(CoreLocationSource.selectHeading(trueHeading: -1, magneticHeading: -1, accuracy: 5) == nil)
    }
}

struct LocationAuthorizationSequenceTests {
    typealias Step = CoreLocationSource.AuthorizationStep

    @Test(arguments: [
        (LocationAuthorization.notDetermined, Step(request: .whenInUse, wantsAlways: true)),
        (.whenInUse, Step(request: .always, wantsAlways: false)),
        (.always, Step(request: nil, wantsAlways: false)),
        (.denied, Step(request: nil, wantsAlways: false)),
        (.restricted, Step(request: nil, wantsAlways: false))
    ])
    func whileRequested(_ current: LocationAuthorization, _ expected: Step) {
        #expect(CoreLocationSource.nextAuthorizationStep(current: current, wantsAlways: true) == expected)
    }

    @Test(arguments: [
        LocationAuthorization.notDetermined, .whenInUse, .always, .denied, .restricted
    ])
    func nothingIsRequestedUnlessAsked(_ current: LocationAuthorization) {
        #expect(CoreLocationSource.nextAuthorizationStep(current: current, wantsAlways: false)
                == Step(request: nil, wantsAlways: false))
    }

    @Test func fullSequenceAsksWhenInUseThenAlwaysOnce() {
        var wantsAlways = true
        var requests: [CoreLocationSource.AuthorizationRequest] = []
        // Status as the delegate would see it after each answer from the user.
        for status in [LocationAuthorization.notDetermined, .notDetermined, .whenInUse, .always] {
            let step = CoreLocationSource.nextAuthorizationStep(current: status, wantsAlways: wantsAlways)
            wantsAlways = step.wantsAlways
            if let request = step.request { requests.append(request) }
        }
        #expect(requests == [.whenInUse, .whenInUse, .always])
        #expect(!wantsAlways)
    }
}

struct LocationControlTests {
    typealias Control = CoreLocationSource.Control

    @Test func startBeforeTheManagerExistsIsAppliedWhenItIsReady() {
        var control = Control()
        #expect(control.start() == [])
        #expect(control.managerReady() == [.startUpdates, .startHeading])
        #expect(control.isRunning)
        #expect(control.isHeadingRunning)
    }

    @Test func requestAuthorizationBeforeTheManagerExistsIsAppliedWhenItIsReady() {
        var control = Control()
        #expect(control.requestAuthorization() == [])
        #expect(control.wantsAlways)
        #expect(control.managerReady() == [.advanceAuthorization])
    }

    @Test func startAndRequestBeforeReadyAreBothApplied() {
        var control = Control()
        _ = control.requestAuthorization()
        _ = control.start()
        #expect(control.managerReady() == [.startUpdates, .startHeading, .advanceAuthorization])
    }

    @Test func theLastOfStartAndStopBeforeReadyWins() {
        var stopped = Control()
        _ = stopped.start()
        _ = stopped.stop()
        #expect(stopped.managerReady() == [])
        #expect(!stopped.isRunning)

        var started = Control()
        _ = started.stop()
        _ = started.start()
        #expect(started.managerReady() == [.startUpdates, .startHeading])
    }

    @Test func nothingPendingMeansNothingOnReady() {
        var control = Control()
        #expect(control.managerReady() == [])
        #expect(control.managerReady() == [])
    }

    @Test func afterReadyCallsActAtOnceAndAreIdempotent() {
        var control = Control()
        _ = control.managerReady()
        #expect(control.start() == [.startUpdates, .startHeading])
        #expect(control.start() == [])
        #expect(control.stop() == [.stopUpdates, .stopHeading])
        #expect(control.stop() == [])
        #expect(control.requestAuthorization() == [.advanceAuthorization])
        #expect(control.managerReady() == [])
    }

    @Test func headingRunsOnlyWithLocationAndWhileActive() {
        var control = Control()
        _ = control.managerReady()
        // In the background before start: location only.
        #expect(control.setHeadingActive(false) == [])
        #expect(control.start() == [.startUpdates])
        #expect(!control.isHeadingRunning)
        #expect(control.setHeadingActive(true) == [.startHeading])
        #expect(control.setHeadingActive(true) == [])
        #expect(control.setHeadingActive(false) == [.stopHeading])
        #expect(control.setHeadingActive(true) == [.startHeading])
        #expect(control.stop() == [.stopUpdates, .stopHeading])
        // Active while stopped: nothing runs until start.
        #expect(control.setHeadingActive(true) == [])
        #expect(control.start() == [.startUpdates, .startHeading])
    }

    @Test func headingActiveBeforeTheManagerExistsIsApplied() {
        var control = Control()
        _ = control.setHeadingActive(false)
        _ = control.start()
        #expect(control.managerReady() == [.startUpdates])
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
        let events: [LocationEvent] = [
            .fix(fix(1)), .heading(HeadingReading(degrees: 10, accuracyDegrees: 5)), .heading(nil),
            .headingUnavailable, .authorization(.always), .fix(fix(2))
        ]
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
