import Foundation
import Testing
@testable import FriendFinderKit

@Suite struct ClockSyncTests {
    static let organizer = OrganizerCredentials(code: "drop sync test organizer code")
    static let start = Date(timeIntervalSince1970: 1_797_076_800)

    // MARK: - Message and estimator

    @Test func messageRoundTrips() throws {
        let message = TimeSyncMessage(kind: .reply, requestID: 0x0102_0304_0506_0708, t1: 1, t2: -2, t3: 1_797_076_800_123_456)
        let data = message.encoded()
        #expect(data.count == TimeSyncMessage.size)
        #expect(TimeSyncMessage(decoding: data) == message)
        #expect(TimeSyncMessage(decoding: data.prefix(33)) == nil)
        var badKind = data
        badKind[1] = 9
        #expect(TimeSyncMessage(decoding: badKind) == nil)
    }

    @Test func ntpFormulasWithSymmetricDelay() throws {
        var estimator = ClockSyncEstimator()
        // Neighbour 0.5 s ahead, 20 ms each way, 5 ms to answer.
        let added = estimator.add(link: LinkID(rawValue: "n"), t1: 100, t2: 100.52, t3: 100.525, t4: 100.045)
        let sample = try #require(added)
        #expect(abs(sample.offset - 0.5) < 1e-9)
        #expect(abs(sample.delay - 0.04) < 1e-9)
    }

    @Test func slowSamplesAreDroppedAndTheFastestKept() {
        var estimator = ClockSyncEstimator()
        let link = LinkID(rawValue: "n")
        #expect(estimator.add(link: link, t1: 0, t2: 0.2, t3: 0.2, t4: 0.4) == nil) // 400 ms round trip
        estimator.add(link: link, t1: 0, t2: 1.1, t3: 1.1, t4: 0.2) // offset 1.0, delay 0.2
        estimator.add(link: link, t1: 10, t2: 11.21, t3: 11.21, t4: 10.02) // offset 1.2, delay 0.02
        estimator.finishRound()
        // Median of {0, 1.2} is 0.6, but one round moves at most 0.5 s.
        #expect(abs(estimator.offset - ClockSyncEstimator.maxStep) < 1e-9)
        #expect(estimator.lastRoundNeighbours == 1)
    }

    @Test func oneLyingNeighbourCannotPullAlone() {
        var estimator = ClockSyncEstimator()
        estimator.add(link: LinkID(rawValue: "a"), t1: 0, t2: 0.01, t3: 0.01, t4: 0)
        estimator.add(link: LinkID(rawValue: "b"), t1: 0, t2: 0.03, t3: 0.03, t4: 0)
        estimator.add(link: LinkID(rawValue: "liar"), t1: 0, t2: 4, t3: 4, t4: 0)
        estimator.finishRound()
        // The liar is farther than 0.4 s from the median of the samples and is ignored; the
        // median of {0, 0.01, 0.03} is 0.01.
        #expect(abs(estimator.offset - 0.01) < 1e-9)
        #expect(estimator.lastRoundNeighbours == 2)
    }

    @Test func correctionIsCapped() {
        var estimator = ClockSyncEstimator()
        for _ in 0..<10 {
            estimator.add(link: LinkID(rawValue: "a"), t1: 0, t2: 60, t3: 60, t4: 0)
            estimator.add(link: LinkID(rawValue: "b"), t1: 0, t2: 60, t3: 60, t4: 0)
            estimator.finishRound()
        }
        #expect(estimator.offset == ClockSyncEstimator.maxCorrection)
    }

    @Test func aRoundWithoutAnswersChangesNothing() {
        var estimator = ClockSyncEstimator()
        #expect(estimator.finishRound() == 0)
        #expect(estimator.offset == 0)
    }

    // MARK: - Two hubs

    struct Phone {
        let hub: DropSyncHub
        let sender = RecordingDropSender()
        let clock: ManualWallClock
        let scheduler = ManualMeshScheduler()

        init(clockAt date: Date) {
            clock = ManualWallClock(date)
            hub = DropSyncHub(
                sender: sender, clock: clock, scheduler: scheduler,
                organizerKey: ClockSyncTests.organizer.verifyingKey, store: InMemoryDropAccessStore(),
                clockSyncEnabled: true
            )
        }

        /// Frames sent since `index`, delivered to `other` as heard over `link`.
        func deliver(from index: Int, to other: Phone, link: LinkID) {
            for (frame, _) in sender.frames.dropFirst(index) {
                other.hub.receive(frame, at: other.clock.now(), link: link)
            }
            other.hub.waitUntilIdle()
        }
    }

    @Test func aPhoneAheadMovesHalfwayTowardsItsNeighbour() {
        let fast = Phone(clockAt: Self.start.addingTimeInterval(0.8))
        let slow = Phone(clockAt: Self.start)

        fast.hub.sendClockRequestForTesting()
        #expect(fast.sender.frames.first?.frame.header.type == .timeSync)
        #expect(fast.sender.frames.first?.frame.header.ttl == 0)
        fast.deliver(from: 0, to: slow, link: LinkID(rawValue: "fast"))
        #expect(slow.hub.counters.timeRequestsAnswered == 1)
        #expect(slow.sender.frames.first?.target == .only(LinkID(rawValue: "fast")))

        slow.deliver(from: 0, to: fast, link: LinkID(rawValue: "slow"))
        #expect(fast.hub.counters.timeSamples == 1)
        fast.hub.finishClockRoundForTesting()
        // The neighbour is 0.8 s behind; the median of {0, -0.8} is -0.4.
        #expect(abs(fast.hub.clockOffset + 0.4) < 0.001)
    }

    @Test func aRelayedTimeFrameIsIgnored() {
        let fast = Phone(clockAt: Self.start)
        let other = Phone(clockAt: Self.start)
        fast.hub.sendClockRequestForTesting()
        var frame = fast.sender.frames[0].frame
        frame.header.ttl = 5
        other.hub.receive(frame, at: Self.start, link: LinkID(rawValue: "x"))
        other.hub.waitUntilIdle()
        #expect(other.hub.counters.timeRequestsAnswered == 0)
    }

    @Test func dropTimesAreGivenInThisPhonesOwnClock() throws {
        // The DJ's clock is the reference; this phone runs 0.8 s ahead.
        let dj = Phone(clockAt: Self.start)
        let phone = Phone(clockAt: Self.start.addingTimeInterval(0.8))

        phone.hub.sendClockRequestForTesting()
        phone.deliver(from: 0, to: dj, link: LinkID(rawValue: "phone"))
        dj.deliver(from: 0, to: phone, link: LinkID(rawValue: "dj"))
        phone.hub.finishClockRoundForTesting()
        let offset = phone.hub.clockOffset
        #expect(abs(offset + 0.4) < 0.001)

        let drop = try dj.hub.sendDrop(
            fireAt: Self.start.addingTimeInterval(10), duration: 5, color: DropColor(red: 1, green: 2, blue: 3),
            effect: .solid, message: "", organizer: Self.organizer
        )
        let sentFrames = dj.sender.frames.count
        dj.deliver(from: sentFrames - 1, to: phone, link: LinkID(rawValue: "dj"))
        let heard = try #require(phone.hub.currentDrops().first)
        #expect(heard.id == drop.id)
        // Mesh time is this phone's clock minus 0.4 s, so the drop fires 0.4 s later on this clock.
        #expect(abs(heard.fireAt.timeIntervalSince(drop.fireAt) - 0.4) < 0.002)
    }
}
