import Foundation
import Testing
@testable import FriendFinderKit

/// Compass readings from the location source to `SelfState` (`me`).
@Suite(.timeLimit(.minutes(1))) struct EngineHeadingTests {
    private func reading(_ degrees: Double, accuracy: Double? = 10) -> LocationEvent {
        .heading(HeadingReading(degrees: degrees, accuracyDegrees: accuracy))
    }

    private func started(_ h: EngineHarness) async throws -> EngineNode {
        let node = h.makeNode("n")
        try await node.engine.start()
        h.settle()
        return node
    }

    @Test func aReadingReachesMeWithItsAccuracy() async throws {
        let h = EngineHarness()
        let node = try await started(h)
        var me = node.engine.me.makeAsyncIterator()
        #expect(await me.next() == SelfState())

        node.location.emit(reading(123.5, accuracy: 18))
        h.fence()
        let state = node.engine.currentSelf()
        #expect(state.headingDegrees == 123.5)
        #expect(state.headingAccuracyDegrees == 18)
        #expect(await me.next() == SelfState(headingDegrees: 123.5, headingAccuracyDegrees: 18))

        node.location.emit(reading(124, accuracy: nil))
        h.advance(0.25)
        #expect(node.engine.currentSelf().headingDegrees == 124)
        #expect(node.engine.currentSelf().headingAccuracyDegrees == nil)
    }

    @Test func aFastCompassIsCoalescedToTenPublishesASecondAndTheLastReadingWins() async throws {
        let h = EngineHarness()
        let node = try await started(h)
        let before = node.engine.currentSelfPublishCount()
        // 60 readings a second for 3 s, as Core Location gives while the phone turns.
        var last = 0.0
        for index in 0..<180 {
            last = Double(index * 2 % 360)
            node.location.emit(reading(last))
            h.advance(1.0 / 60)
        }
        h.advance(0.2)
        let published = node.engine.currentSelfPublishCount() - before
        #expect(published <= 31)
        #expect(published >= 25)
        #expect(node.engine.currentSelf().headingDegrees == last)
    }

    @Test func aHeadingNeverDelaysOrReordersAFix() async throws {
        let h = EngineHarness()
        let node = try await started(h)
        node.location.emit(reading(10))
        node.location.emit(reading(20)) // within 0.1 s: waits
        h.fence()
        #expect(node.engine.currentSelf().headingDegrees == 10)
        let count = node.engine.currentSelfPublishCount()

        // The fix goes out at once, no time passing, and carries the waiting heading.
        let fix = h.fix()
        node.location.emit(.fix(fix))
        node.location.emit(reading(30))
        h.fence()
        let state = node.engine.currentSelf()
        #expect(state.coordinate == fix.coordinate)
        #expect(state.updatedAt == fix.timestamp)
        #expect(state.headingDegrees == 20)
        #expect(node.engine.currentSelfPublishCount() == count + 1)

        // The reading after the fix waits its 0.1 s, then goes out once.
        h.advance(0.25)
        #expect(node.engine.currentSelf().headingDegrees == 30)
        #expect(node.engine.currentSelf().coordinate == fix.coordinate)
        #expect(node.engine.currentSelfPublishCount() == count + 2)
    }

    @Test func unusableReadingsKeepTheLastDirectionForFiveSeconds() async throws {
        let h = EngineHarness()
        let node = try await started(h)
        node.location.emit(reading(90, accuracy: 25))
        h.advance(1)
        node.location.emit(.heading(nil))
        h.advance(2)
        node.location.emit(.heading(nil))
        h.advance(2.5)
        #expect(node.engine.currentSelf().headingDegrees == 90)
        h.advance(0.75)
        #expect(node.engine.currentSelf().headingDegrees == nil)
        #expect(node.engine.currentSelf().headingAccuracyDegrees == nil)

        // A usable reading inside the wait cancels it.
        node.location.emit(reading(100))
        h.advance(1)
        node.location.emit(.heading(nil))
        h.advance(3)
        node.location.emit(reading(110))
        h.advance(4)
        #expect(node.engine.currentSelf().headingDegrees == 110)
        h.advance(10)
        #expect(node.engine.currentSelf().headingDegrees == 110)
    }

    @Test func noCompassMeansNilAtOnce() async throws {
        let h = EngineHarness()
        let node = try await started(h)
        node.location.emit(reading(45))
        h.advance(1)
        node.location.emit(.headingUnavailable)
        h.fence()
        #expect(node.engine.currentSelf().headingDegrees == nil)
    }

    @Test func refusedLocationClearsTheHeadingAndIgnoresReadingsUntilAllowedAgain() async throws {
        let h = EngineHarness()
        let node = try await started(h)
        h.emitFix(h.fix(), on: node)
        node.location.emit(reading(45))
        h.advance(1)
        #expect(node.engine.currentSelf().headingDegrees == 45)

        node.location.emit(.authorization(.denied))
        h.fence()
        #expect(node.engine.currentSelf() == SelfState())
        node.location.emit(reading(50))
        h.advance(1)
        #expect(node.engine.currentSelf().headingDegrees == nil)

        node.location.emit(.authorization(.whenInUse))
        node.location.emit(reading(55))
        h.advance(1)
        #expect(node.engine.currentSelf().headingDegrees == 55)
    }

    @Test func headingFollowsTheRunAndTheForeground() async throws {
        let h = EngineHarness()
        let node = h.makeNode("n")
        try await node.engine.start()
        h.settle()
        #expect(node.location.headingActiveHistory == [true])
        h.emitFix(h.fix(), on: node)
        node.location.emit(reading(200))
        h.advance(1)

        node.environment.send(.didEnterBackground)
        h.fence()
        node.environment.send(.didBecomeActive)
        h.fence()
        #expect(node.location.headingActiveHistory == [true, false, true])

        // Stopped: heading updates stop with location, and the direction is not kept.
        node.engine.stop()
        h.fence()
        #expect(node.engine.currentSelf().headingDegrees == nil)
        #expect(node.engine.currentSelf().coordinate != nil)

        // Started in the background (a relaunch by iOS): heading stays off until the app is active.
        node.environment.send(.didEnterBackground)
        h.fence()
        try await node.engine.start()
        h.fence()
        #expect(node.location.headingActiveHistory == [true, false, true, false, false])
    }

    @Test func aReadingInFlightAtStopBringsNoStaleHeadingBack() async throws {
        let h = EngineHarness()
        let node = try await started(h)
        node.location.emit(reading(200))
        h.advance(1)
        #expect(node.engine.currentSelf().headingDegrees == 200)

        node.engine.stop()
        h.fence()
        #expect(node.engine.currentSelf().headingDegrees == nil)

        // Delivered after the stop: a usable reading, an unusable one, and "no compass".
        node.location.emit(reading(210))
        node.location.emit(.heading(nil))
        node.location.emit(.headingUnavailable)
        h.advance(10)
        #expect(node.engine.currentSelf().headingDegrees == nil)
        #expect(node.engine.currentSelf().headingAccuracyDegrees == nil)

        // The next run starts clean and takes readings again.
        try await node.engine.start()
        h.settle()
        node.location.emit(reading(40))
        h.advance(1)
        #expect(node.engine.currentSelf().headingDegrees == 40)
    }
}
