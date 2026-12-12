import Foundation
import Testing
@testable import FriendFinderKit

// A has the smallest member ID, so A keeps its offer when both offer at once.
private let idA = FriendID(rawValue: 0x0000_0000_0000_00A1)
private let idB = FriendID(rawValue: 0x0000_0000_0000_00B2)
private let idC = FriendID(rawValue: 0x0000_0000_0000_00C3)
private let t0 = Date(timeIntervalSince1970: 1_797_076_800)

/// Phones wired back to back: every packet goes through the wire encoding to the session it
/// is addressed to, and that session's replies are delivered in turn until nothing is left.
private final class Network {
    var now = t0
    private(set) var sessions: [FriendID: PrecisionSession] = [:]
    private(set) var radios: [FriendID: FakeRanging] = [:]
    /// Every packet that reached a phone, in order.
    private(set) var delivered: [PrecisionPacket] = []
    /// Packets for which this returns `true` are lost.
    var drop: (PrecisionPacket) -> Bool = { _ in false }

    @discardableResult
    func add(_ id: FriendID, radio: FakeRanging? = nil, config: PrecisionConfig = .standard) -> PrecisionSession {
        let radio = radio ?? FakeRanging(seed: UInt8(truncatingIfNeeded: id.rawValue))
        let session = PrecisionSession(me: id, ranging: radio, config: config, random: SplitMix64(seed: id.rawValue))
        sessions[id] = session
        radios[id] = radio
        return session
    }

    subscript(id: FriendID) -> PrecisionSession { sessions[id]! }
    func radio(_ id: FriendID) -> FakeRanging { radios[id]! }

    func send(_ packets: [PrecisionPacket]) {
        var queue = packets
        while !queue.isEmpty {
            let packet = queue.removeFirst()
            if drop(packet) { continue }
            guard let wire = try? PrecisionPacket(decoding: packet.encoded()) else {
                Issue.record("a packet did not survive the wire")
                continue
            }
            #expect(wire == packet)
            delivered.append(wire)
            guard let session = sessions[wire.to] else { continue }
            queue += session.handle(wire, from: wire.from, now: now)
        }
    }

    func advance(by seconds: TimeInterval) {
        now = now.addingTimeInterval(seconds)
    }

    /// Ticks every phone and delivers what the ticks send.
    func tickAll() {
        for id in sessions.keys.sorted(by: { $0.rawValue < $1.rawValue }) {
            send(sessions[id]!.tick(now: now))
        }
    }

    /// The two radios run against each other's live token.
    func areRangingEachOther(_ first: FriendID, _ second: FriendID) -> Bool {
        let a = radio(first), b = radio(second)
        guard let tokenA = a.liveToken, let tokenB = b.liveToken else { return false }
        return a.runningPeerToken == tokenB && b.runningPeerToken == tokenA
    }

    func delivered(_ kind: PrecisionPacket.Kind) -> [PrecisionPacket] {
        delivered.filter { $0.kind == kind }
    }
}

private func searching(_ friend: FriendID) -> PrecisionState {
    PrecisionState(friend: friend, availability: .searching, reading: nil)
}

private func ended(_ friend: FriendID, _ reason: PrecisionUnavailableReason) -> PrecisionState {
    PrecisionState(friend: friend, availability: .unavailable(reason: reason), reading: nil)
}

@Suite struct PrecisionSessionTests {
    /// A finds B; both reach the ranging phase (searching until a measurement).
    private func connected() -> Network {
        let net = Network()
        net.add(idA)
        net.add(idB)
        net.send(net[idA].start(friend: idB, now: net.now))
        return net
    }

    // MARK: Exchange

    @Test func offerThenAnswerLeadsBothToRanging() {
        let net = connected()
        #expect(net.delivered(.offer).count == 5) // a 400-byte token
        #expect(net.delivered(.answer).count == 5)
        #expect(net.areRangingEachOther(idA, idB))
        #expect(net[idA].state == searching(idB))
        #expect(net[idB].state == searching(idA))
        #expect(net.radio(idA).begins.count == 1)
        #expect(net.radio(idB).begins.count == 1)
        #expect(net.radio(idA).begins.first?.cameraAssistance == true)
        #expect(net.radio(idA).tokensMade.count == 1)
        #expect(net.radio(idB).tokensMade.count == 1)
    }

    @Test func measurementsAppearInState() {
        let net = connected()
        net.advance(by: 1)
        net[idA].handle(.measurement(distanceMeters: 1.234, directionDegrees: 15), now: net.now)
        net[idB].handle(.measurement(distanceMeters: 1.25, directionDegrees: nil), now: net.now)

        let a = net[idA].state
        #expect(a.friend == idB)
        #expect(a.availability == .ranging)
        #expect(a.reading == PrecisionReading(
            friend: idB, distanceMeters: 1.234, directionDegrees: 15, directionNeedsCamera: false, updatedAt: net.now
        ))
        let b = net[idB].state
        #expect(b.availability == .ranging)
        #expect(b.reading?.friend == idA)
        #expect(b.reading?.directionDegrees == nil)
        #expect(b.reading?.directionNeedsCamera == true)

        // An update with neither distance nor direction is not a measurement.
        net.advance(by: 1)
        net[idA].handle(.measurement(distanceMeters: nil, directionDegrees: nil), now: net.now)
        #expect(net[idA].state.reading?.updatedAt == t0.addingTimeInterval(1))
    }

    @Test func withoutCameraAssistanceNoCameraHint() {
        let net = Network()
        net.add(idA, config: PrecisionConfig(useCameraAssistance: false))
        net.add(idB)
        net.send(net[idA].start(friend: idB, now: net.now))
        #expect(net.radio(idA).begins.first?.cameraAssistance == false)
        net[idA].handle(.measurement(distanceMeters: 2, directionDegrees: nil), now: net.now)
        #expect(net[idA].state.reading?.directionNeedsCamera == false)
    }

    @Test func dropsToSearchingAfterThreeSecondsAndGivesUpAfterSixty() {
        let net = connected()
        net[idA].handle(.measurement(distanceMeters: 3, directionDegrees: nil), now: net.now)
        let reading = net[idA].state.reading

        net.now = t0.addingTimeInterval(2.5)
        net.tickAll()
        #expect(net[idA].state.availability == .ranging)
        net.now = t0.addingTimeInterval(3)
        net.tickAll()
        #expect(net[idA].state.availability == .searching)
        #expect(net[idA].state.reading == reading) // the last reading stays, with its age

        // Peer events drop to searching at once.
        net[idA].handle(.measurement(distanceMeters: 3, directionDegrees: nil), now: net.now)
        net[idB].handle(.measurement(distanceMeters: 3, directionDegrees: nil), now: net.now)
        #expect(net[idA].state.availability == .ranging)
        net[idA].handle(.peerLost, now: net.now)
        #expect(net[idA].state.availability == .searching)

        // 60 s after the last measurement (at 3 s), not after the first.
        net.now = t0.addingTimeInterval(62)
        net.tickAll()
        #expect(net[idA].state.friend == idB)
        #expect(net.delivered(.stop).isEmpty)
        net.now = t0.addingTimeInterval(63)
        net.tickAll()
        #expect(net[idA].state == ended(idB, .friendNotReachable))
        // A's stop reached B, which ended too.
        #expect(net[idB].state == ended(idA, .friendNotReachable))
        #expect(net.delivered(.stop).count == 1)
        #expect(net.radio(idA).liveToken == nil)
        #expect(net.radio(idB).liveToken == nil)
    }

    @Test func givesUpAfterSixtySecondsWithoutAnyMeasurement() {
        let net = connected()
        net.advance(by: 59)
        net.tickAll()
        #expect(net[idA].state == searching(idB))
        net.advance(by: 1)
        net.tickAll()
        #expect(net[idA].state == ended(idB, .friendNotReachable))
        #expect(net[idB].state == ended(idA, .friendNotReachable))
    }

    // MARK: Simultaneous offers

    @Test(arguments: [true, false])
    func simultaneousOffersResolveWithTheTieBreak(aFirst: Bool) {
        let net = Network()
        net.add(idA)
        net.add(idB)
        let offersA = net[idA].start(friend: idB, now: net.now)
        let offersB = net[idB].start(friend: idA, now: net.now)
        net.send(aFirst ? offersA + offersB : offersB + offersA)

        #expect(net.areRangingEachOther(idA, idB))
        // A (smaller ID) kept its offer; B answered it with the token it had already made.
        #expect(net.delivered(.answer).allSatisfy { $0.from == idB && $0.sessionNonce == offersA[0].sessionNonce })
        #expect(net.delivered(.answer).count == 5)
        #expect(net.radio(idA).tokensMade.count == 1)
        #expect(net.radio(idB).tokensMade.count == 1)
        #expect(net.radio(idA).begins.count == 1)
        #expect(net.radio(idB).begins.count == 1)
        #expect(net.delivered(.decline).isEmpty)

        // Late copies of B's superseded offer change nothing.
        net.send(offersB)
        #expect(net.areRangingEachOther(idA, idB))
        #expect(net.radio(idA).begins.count == 1)
    }

    // MARK: Re-send and give-up

    @Test func offerIsResentEveryThreeSecondsThenGivesUp() {
        let net = Network()
        net.add(idA)
        net.add(idB)
        net.drop = { $0.to == idB }
        net.send(net[idA].start(friend: idB, now: net.now))
        var sends: [TimeInterval] = []
        for second in 1...16 {
            net.advance(by: 1)
            let packets = net[idA].tick(now: net.now)
            if packets.first?.kind == .offer {
                #expect(packets.count == 5)
                sends.append(Double(second))
            }
            if second < 15 {
                #expect(net[idA].state == searching(idB))
                #expect(packets.allSatisfy { $0.kind == .offer })
            } else if second == 15 {
                #expect(packets.map(\.kind) == [.stop])
            } else {
                #expect(packets.isEmpty)
            }
        }
        #expect(sends == [3, 6, 9, 12])
        #expect(net[idA].state == ended(idB, .friendNotReachable))
        #expect(net.radio(idA).liveToken == nil)
        #expect(net[idB].state == .idle)
    }

    @Test func lostAnswerPartRecoversThroughTheResend() {
        let net = Network()
        net.add(idA)
        net.add(idB)
        var droppedOnce = false
        net.drop = { packet in
            guard !droppedOnce, packet.kind == .answer, packet.partIndex == 0 else { return false }
            droppedOnce = true
            return true
        }
        net.send(net[idA].start(friend: idB, now: net.now))
        #expect(droppedOnce)
        #expect(net[idA].state == searching(idB))
        #expect(net.radio(idA).runningPeerToken == nil)
        #expect(net.radio(idB).runningPeerToken != nil)

        net.advance(by: 3)
        net.tickAll()
        #expect(net.areRangingEachOther(idA, idB))
        // B answered the repeated offer with the same token, without a new session.
        #expect(net.radio(idB).tokensMade.count == 1)
        #expect(net.radio(idB).begins.count == 1)
        #expect(net.delivered(.answer).count == 9)
    }

    // MARK: Busy, stop, background

    @Test func declinesAnOfferWhileBusy() {
        let net = connected()
        net.add(idC)
        let stopsBefore = net.radio(idA).stopCount
        net.send(net[idC].start(friend: idA, now: net.now))

        #expect(net.delivered(.decline).count == 1)
        #expect(net.delivered(.decline).first?.reason == .busy)
        #expect(net[idC].state == ended(idA, .friendNotReachable))
        #expect(net.radio(idC).liveToken == nil)
        #expect(net[idA].state == searching(idB))
        #expect(net.radio(idA).stopCount == stopsBefore)
        #expect(net.areRangingEachOther(idA, idB))
    }

    @Test(arguments: [true, false])
    func stopFromEitherSideStopsBoth(aStops: Bool) {
        let net = connected()
        let (stopper, other) = aStops ? (idA, idB) : (idB, idA)
        net.send(net[stopper].stop(now: net.now))
        #expect(net[stopper].state == .idle)
        #expect(net[other].state == ended(stopper, .friendNotReachable))
        #expect(net.radio(idA).liveToken == nil)
        #expect(net.radio(idB).liveToken == nil)
        #expect(net.delivered(.stop).count == 1)
        // Stopping again sends nothing.
        #expect(net[stopper].stop(now: net.now).isEmpty)
        #expect(net[other].stop(now: net.now).isEmpty)
        #expect(net[other].state == .idle)
    }

    @Test func backgroundOnOneSideStopsBothAndResumesWhenActive() {
        let net = connected()
        net.send(net[idA].appDidEnterBackground(now: net.now))
        #expect(net[idA].state == ended(idB, .appInBackground))
        #expect(net[idB].state == ended(idA, .friendAppInBackground))
        #expect(net.delivered(.stop).first?.reason == .inBackground)
        #expect(net.radio(idA).liveToken == nil)
        #expect(net.radio(idB).liveToken == nil)

        // Nothing happens in the background.
        net.advance(by: 5)
        #expect(net[idA].tick(now: net.now).isEmpty)
        net[idA].handle(.measurement(distanceMeters: 1, directionDegrees: nil), now: net.now)
        #expect(net[idA].state == ended(idB, .appInBackground))

        // An offer reaching a phone in the background is declined.
        net.send(net[idB].start(friend: idA, now: net.now))
        #expect(net.delivered(.decline).count == 1)
        #expect(net[idB].state == ended(idA, .friendAppInBackground))

        // Back in the foreground, A starts over and B accepts.
        net.send(net[idA].appDidBecomeActive(now: net.now))
        #expect(net.areRangingEachOther(idA, idB))
        #expect(net[idA].state == searching(idB))
        #expect(net[idB].state == searching(idA))
    }

    @Test func startInTheBackgroundWaitsForTheForeground() {
        let net = Network()
        net.add(idA)
        net.add(idB)
        #expect(net[idA].appDidEnterBackground(now: net.now).isEmpty)
        #expect(net[idA].start(friend: idB, now: net.now).isEmpty)
        #expect(net[idA].state == ended(idB, .appInBackground))
        net.send(net[idA].appDidBecomeActive(now: net.now))
        #expect(net.areRangingEachOther(idA, idB))
    }

    // MARK: Stale and misaddressed packets

    @Test func packetsWithAnOldSessionNonceAreIgnored() {
        let net = connected()
        let oldAnswers = net.delivered(.answer)
        let oldNonce = oldAnswers[0].sessionNonce
        let oldStop = PrecisionPacket.control(from: idA, to: idB, kind: .stop, reason: .none, sessionNonce: oldNonce)

        // A stops and starts again; the new offer is lost, so A is offering under a new nonce.
        net.send(net[idA].stop(now: net.now))
        net.drop = { $0.to == idB }
        let newOffer = net[idA].start(friend: idB, now: net.now)
        net.send(newOffer)
        #expect(newOffer[0].sessionNonce != oldNonce)
        let beginsBefore = net.radio(idA).begins.count

        net.drop = { _ in false }
        net.send(oldAnswers)
        #expect(net[idA].state == searching(idB))
        #expect(net.radio(idA).begins.count == beginsBefore)

        // The new offer gets through; then the old stop reaches B and is ignored.
        net.send(newOffer)
        #expect(net.areRangingEachOther(idA, idB))
        net.send([oldStop])
        #expect(net[idB].state == searching(idA))
        #expect(net.areRangingEachOther(idA, idB))
    }

    @Test func offersForSomeoneElseAreIgnored() throws {
        let net = Network()
        net.add(idA)
        net.add(idC)
        let offer = net[idA].start(friend: idB, now: net.now)
        for packet in offer {
            #expect(net[idC].handle(packet, from: idA, now: net.now).isEmpty)
        }
        #expect(net[idC].state == .idle)
        #expect(net.radio(idC).tokensMade.isEmpty)

        // A packet whose `from` is not the member it came from is ignored too.
        let toC = try #require(PrecisionPacket.parts(from: idA, to: idC, kind: .offer, sessionNonce: 5, token: Data(count: 50)))
        #expect(net[idC].handle(toC[0], from: idB, now: net.now).isEmpty)
        #expect(net[idC].state == .idle)

        // Finding oneself does nothing.
        #expect(net[idA].start(friend: idA, now: net.now).isEmpty)
    }

    // MARK: Unsupported phones

    @Test func unsupportedPhoneReportsUnsupported() {
        let net = Network()
        net.add(idA, radio: .unsupported)
        net.add(idB)
        #expect(net[idA].state == PrecisionState(friend: nil, availability: .unsupported, reading: nil))
        #expect(net[idA].start(friend: idB, now: net.now).isEmpty)
        #expect(net[idA].state == PrecisionState(friend: idB, availability: .unsupported, reading: nil))
        #expect(net[idA].stop(now: net.now).isEmpty)
        #expect(net[idA].state.availability == .unsupported)
    }

    @Test func unsupportedFriendIsReported() {
        let net = Network()
        net.add(idA)
        net.add(idB, radio: .unsupported)
        net.send(net[idA].start(friend: idB, now: net.now))
        // One decline for the whole offer, not one per part.
        #expect(net.delivered(.decline).count == 1)
        #expect(net.delivered(.decline).first?.reason == .unsupported)
        #expect(net[idA].state == ended(idB, .friendUnsupported))
        #expect(net.radio(idA).liveToken == nil)
        #expect(net[idB].state.friend == nil)
    }

    // MARK: Invalidation

    @Test func invalidationLeadsToAFreshOfferAtMostOncePerFiveSeconds() {
        let net = connected()
        let firstNonce = net.delivered(.offer)[0].sessionNonce
        let firstTokenB = net.radio(idB).liveToken

        net.advance(by: 10)
        net[idA].handle(.measurement(distanceMeters: 1, directionDegrees: nil), now: net.now)
        net[idA].handle(.invalidated, now: net.now)
        #expect(net[idA].state.availability == .searching)
        let offerCount = net.delivered(.offer).count
        net.tickAll()
        let fresh = Array(net.delivered(.offer).dropFirst(offerCount))
        #expect(fresh.count == 5)
        #expect(fresh[0].sessionNonce != firstNonce)
        // B accepted the fresh offer with a fresh session of its own.
        #expect(net.areRangingEachOther(idA, idB))
        #expect(net.radio(idB).liveToken != firstTokenB)
        #expect(net.radio(idA).tokensMade.count == 2)
        // The last reading stays while the session is rebuilt.
        #expect(net[idA].state.reading?.distanceMeters == 1)

        // Invalidated again one second later: the next fresh offer waits for the spacing.
        net.advance(by: 1)
        net[idA].handle(.invalidated, now: net.now)
        for _ in 1...3 {
            net.advance(by: 1)
            #expect(net[idA].tick(now: net.now).isEmpty)
        }
        net.now = t0.addingTimeInterval(14.9)
        #expect(net[idA].tick(now: net.now).isEmpty)
        net.now = t0.addingTimeInterval(15)
        let again = net[idA].tick(now: net.now)
        #expect(again.count == 5 && again.allSatisfy { $0.kind == .offer })
        #expect(again[0].sessionNonce != fresh[0].sessionNonce)
    }

    @Test func invalidationOnTheAnsweringSideAlsoRestarts() {
        let net = connected()
        net[idB].handle(.invalidated, now: net.now)
        net.tickAll()
        #expect(net.areRangingEachOther(idA, idB))
        #expect(net.radio(idB).tokensMade.count == 2)
        #expect(net.delivered(.offer).last?.from == idB)
    }

    @Test func repeatedInvalidationWithoutMeasurementEndsAsSessionFailed() {
        let net = connected()
        for _ in 0..<3 {
            net[idA].handle(.invalidated, now: net.now)
            net.tickAll()
            #expect(net.areRangingEachOther(idA, idB))
            net.advance(by: 5)
        }
        net[idA].handle(.invalidated, now: net.now)
        net.tickAll()
        #expect(net[idA].state == ended(idB, .sessionFailed))
        #expect(net[idB].state == ended(idA, .sessionFailed))
        #expect(net.radio(idA).liveToken == nil)
        #expect(net.radio(idB).liveToken == nil)
    }

    @Test func failingToRunEndsAsSessionFailed() {
        let net = Network()
        net.add(idA)
        let radioB = FakeRanging(seed: 2)
        radioB.beginSucceeds = false
        net.add(idB, radio: radioB)
        net.send(net[idA].start(friend: idB, now: net.now))
        #expect(net[idB].state == ended(idA, .sessionFailed))
        #expect(net[idA].state == ended(idB, .sessionFailed))
        #expect(net.delivered(.decline).first?.reason == .failed)
    }

    // MARK: Replacing an attempt

    @Test func startingAnotherFriendStopsTheFirst() {
        let net = connected()
        net.add(idC)
        net.send(net[idA].start(friend: idC, now: net.now))
        #expect(net[idB].state == ended(idA, .friendNotReachable))
        #expect(net[idA].state == searching(idC))
        #expect(net.areRangingEachOther(idA, idC))
        // Starting the same friend again changes nothing.
        #expect(net[idA].start(friend: idC, now: net.now).isEmpty)
    }

    @Test func rangingHandlerIsWiredThroughTheSeam() {
        let net = connected()
        let session = net[idA]
        let now = net.now
        // In the engine the handler hops to the engine queue; here it calls straight in.
        nonisolated(unsafe) let target = session
        net.radio(idA).setHandler { event in target.handle(event, now: now) }
        net.radio(idA).emit(.measurement(distanceMeters: 0.42, directionDegrees: -30))
        #expect(session.state.reading?.distanceMeters == 0.42)
        #expect(session.state.reading?.directionDegrees == -30)
    }
}
