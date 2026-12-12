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

    /// A radio event at phone `id`, from the session of `generation` (by default the last one
    /// its radio made); delivers what the phone sends in reply.
    func event(_ id: FriendID, _ event: PrecisionRangingEvent, generation: UInt64? = nil) {
        send(sessions[id]!.handle(event, generation: generation ?? radio(id).generation, now: now))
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
        net.event(idA, .measurement(distanceMeters: 1.234, directionDegrees: 15))
        net.event(idB, .measurement(distanceMeters: 1.25, directionDegrees: nil))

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
        net.event(idA, .measurement(distanceMeters: nil, directionDegrees: nil))
        #expect(net[idA].state.reading?.updatedAt == t0.addingTimeInterval(1))
    }

    @Test func withoutCameraAssistanceNoCameraHint() {
        let net = Network()
        net.add(idA, config: PrecisionConfig(useCameraAssistance: false))
        net.add(idB)
        net.send(net[idA].start(friend: idB, now: net.now))
        #expect(net.radio(idA).begins.first?.cameraAssistance == false)
        net.event(idA, .measurement(distanceMeters: 2, directionDegrees: nil))
        #expect(net[idA].state.reading?.directionNeedsCamera == false)
    }

    @Test func dropsToSearchingAfterThreeSecondsAndGivesUpAfterSixty() {
        let net = connected()
        net.event(idA, .measurement(distanceMeters: 3, directionDegrees: nil))
        let reading = net[idA].state.reading

        net.now = t0.addingTimeInterval(2.5)
        net.tickAll()
        #expect(net[idA].state.availability == .ranging)
        net.now = t0.addingTimeInterval(3)
        net.tickAll()
        #expect(net[idA].state.availability == .searching)
        #expect(net[idA].state.reading == reading) // the last reading stays, with its age

        // Peer events drop to searching at once.
        net.event(idA, .measurement(distanceMeters: 3, directionDegrees: nil))
        net.event(idB, .measurement(distanceMeters: 3, directionDegrees: nil))
        #expect(net[idA].state.availability == .ranging)
        net.event(idA, .peerLost)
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

    @Test func supersededOfferStaysIgnoredAfterTheAnsweredAttemptEnds() {
        let net = Network()
        net.add(idA)
        net.add(idB)
        let offersA = net[idA].start(friend: idB, now: net.now)
        let offersB = net[idB].start(friend: idA, now: net.now)
        net.send(offersB + offersA)
        #expect(net.areRangingEachOther(idA, idB))

        // B gave its offer up when it answered A's, so a copy arriving after A stopped is late.
        net.send(net[idA].stop(now: net.now))
        net.send(offersB)
        #expect(net[idA].state == .idle)
        #expect(net.radio(idA).liveToken == nil)
        #expect(net.radio(idA).tokensMade.count == 1)
        #expect(net.delivered(.answer).allSatisfy { $0.from == idB })
    }

    @Test func lateTieBreakOfferAfterTheAnswerIsIgnored() {
        let net = Network()
        net.add(idA)
        net.add(idB)
        let offersA = net[idA].start(friend: idB, now: net.now)
        let offersB = net[idB].start(friend: idA, now: net.now)
        // A's offer and B's answer go through before B's own offer reaches A.
        net.send(offersA)
        #expect(net.areRangingEachOther(idA, idB))
        net.send(offersB)
        #expect(net.areRangingEachOther(idA, idB))
        #expect(net.radio(idA).tokensMade.count == 1)
        #expect(net.delivered(.answer).allSatisfy { $0.from == idB })
    }

    @Test func supersededOfferIsAcceptedOnceTheAttemptEnds() {
        let net = Network()
        net.add(idA)
        net.add(idB)
        // A's offers never reach B; B's do reach A.
        net.drop = { $0.from == idA && $0.kind == .offer }
        net.send(net[idA].start(friend: idB, now: net.now))
        net.send(net[idB].start(friend: idA, now: net.now))
        // A has the smaller ID, so it keeps its own offer and ignores B's.
        #expect(net.delivered(.answer).isEmpty)
        #expect(net[idA].state == searching(idB))

        // A's user stops. B still wants to find A and keeps sending its offer, which A, now
        // idle, accepts like any other.
        net.send(net[idA].stop(now: net.now))
        #expect(net[idA].state == .idle)
        net.advance(by: 3)
        net.tickAll()
        #expect(net.areRangingEachOther(idA, idB))
        #expect(net[idA].state == searching(idB))
        #expect(net[idB].state == searching(idA))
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
        net.event(idA, .measurement(distanceMeters: 1, directionDegrees: nil))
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
        net.event(idA, .measurement(distanceMeters: 1, directionDegrees: nil))
        net.event(idA, .invalidated(.other))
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
        net.event(idA, .invalidated(.other))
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
        net.event(idB, .invalidated(.other))
        net.tickAll()
        #expect(net.areRangingEachOther(idA, idB))
        #expect(net.radio(idB).tokensMade.count == 2)
        #expect(net.delivered(.offer).last?.from == idB)
    }

    @Test func repeatedInvalidationWithoutMeasurementEndsAsSessionFailed() {
        let net = connected()
        for _ in 0..<3 {
            net.event(idA, .invalidated(.other))
            net.tickAll()
            #expect(net.areRangingEachOther(idA, idB))
            net.advance(by: 5)
        }
        net.event(idA, .invalidated(.other))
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

    // MARK: Late offers

    @Test func lateOfferUnderAnOldNonceDoesNotReplaceTheRunningSession() {
        let net = connected()
        let firstOffer = net.delivered(.offer)
        // A's session is invalidated; A offers again under a new nonce and B accepts.
        net.event(idA, .invalidated(.other))
        net.tickAll()
        #expect(net.areRangingEachOther(idA, idB))
        let tokensB = net.radio(idB).tokensMade.count
        let answers = net.delivered(.answer).count

        // A delayed copy of the first offer reaches B.
        net.send(firstOffer)
        #expect(net.areRangingEachOther(idA, idB))
        #expect(net.radio(idB).tokensMade.count == tokensB)
        #expect(net.delivered(.answer).count == answers)
        #expect(net[idB].state == searching(idA))
    }

    @Test(arguments: [true, false])
    func lateOfferAfterAStopDoesNotStartAgain(aStops: Bool) {
        let net = connected()
        let offer = net.delivered(.offer)
        net.send(net[aStops ? idA : idB].stop(now: net.now))
        let stateB = net[idB].state
        let tokensB = net.radio(idB).tokensMade.count

        net.send(offer)
        #expect(net[idB].state == stateB)
        #expect(net.radio(idB).liveToken == nil)
        #expect(net.radio(idB).tokensMade.count == tokensB)
        #expect(net.delivered(.answer).count == 5)
    }

    @Test func lateOfferAfterADeclineIsIgnored() {
        let net = connected()
        net.add(idC)
        net.drop = { $0.from == idC && $0.partIndex > 0 }
        let offerC = net[idC].start(friend: idA, now: net.now)
        net.send(offerC)
        #expect(net.delivered(.decline).count == 1)
        #expect(net[idC].state == ended(idA, .friendNotReachable))

        // A becomes free; a delayed copy of C's offer arrives after C gave up.
        net.send(net[idB].stop(now: net.now))
        let tokensA = net.radio(idA).tokensMade.count
        net.drop = { _ in false }
        net.send(offerC)
        #expect(net[idA].state == ended(idB, .friendNotReachable))
        #expect(net.radio(idA).tokensMade.count == tokensA)
        #expect(net.radio(idA).liveToken == nil)
        #expect(net.delivered(.answer).allSatisfy { $0.to == idA })
    }

    // MARK: Background on the answering side

    @Test func answeringSideDoesNotStartAgainAfterTheBackground() {
        let net = connected()
        // B only answered A's offer, then goes to the background.
        net.send(net[idB].appDidEnterBackground(now: net.now))
        #expect(net[idA].state == ended(idB, .friendAppInBackground))
        #expect(net[idB].state == ended(idA, .appInBackground))
        // A's user gives up.
        net.send(net[idA].stop(now: net.now))
        let offers = net.delivered(.offer).count

        // B comes back: it does not find A on its own, and A stays stopped.
        #expect(net[idB].appDidBecomeActive(now: net.now).isEmpty)
        #expect(net[idB].state == .idle)
        #expect(net[idA].state == .idle)
        #expect(net.delivered(.offer).count == offers)
        #expect(net.radio(idA).liveToken == nil)
        #expect(net.radio(idB).liveToken == nil)
    }

    @Test func userStartedAttemptOnTheAnsweringSideStartsAgainAfterTheBackground() {
        let net = Network()
        net.add(idA)
        net.add(idB)
        // Both users start; B answers A's offer (A has the smaller ID), but B's user asked too.
        let offersA = net[idA].start(friend: idB, now: net.now)
        let offersB = net[idB].start(friend: idA, now: net.now)
        net.send(offersA + offersB)
        #expect(net.areRangingEachOther(idA, idB))
        net.send(net[idB].appDidEnterBackground(now: net.now))
        net.send(net[idB].appDidBecomeActive(now: net.now))
        #expect(net.areRangingEachOther(idA, idB))
        #expect(net[idB].state == searching(idA))
    }

    // MARK: Kinds of invalidation

    @Test func refusedPermissionEndsAtOnce() {
        let net = connected()
        net.event(idA, .invalidated(.permissionDenied))
        #expect(net[idA].state == ended(idB, .sessionFailed))
        #expect(net[idB].state == ended(idA, .sessionFailed))
        #expect(net.radio(idA).liveToken == nil)
        #expect(net.radio(idB).liveToken == nil)
        let offers = net.delivered(.offer).count
        net.advance(by: 5)
        net.tickAll()
        #expect(net.delivered(.offer).count == offers)
        #expect(net[idA].state == ended(idB, .sessionFailed))
    }

    @Test func refusedPermissionWhileOfferingEndsAtOnce() {
        let net = Network()
        net.add(idA)
        net.add(idB)
        net.drop = { $0.to == idB }
        net.send(net[idA].start(friend: idB, now: net.now))
        net.event(idA, .invalidated(.permissionDenied))
        #expect(net[idA].state == ended(idB, .sessionFailed))
        #expect(net.radio(idA).liveToken == nil)
        net.advance(by: 3)
        #expect(net[idA].tick(now: net.now).isEmpty)
    }

    @Test func cameraAssistanceFailureRetriesOnceWithoutTheCamera() {
        let net = connected()
        #expect(net.radio(idA).begins.last?.cameraAssistance == true)
        net.event(idA, .invalidated(.cameraAssistanceUnavailable))
        net.tickAll()
        #expect(net.areRangingEachOther(idA, idB))
        #expect(net.radio(idA).begins.last?.cameraAssistance == false)
        // B's phone is not affected.
        #expect(net.radio(idB).begins.last?.cameraAssistance == true)
        // Distance works; no camera hint, the camera is not in use.
        net.event(idA, .measurement(distanceMeters: 2, directionDegrees: nil))
        #expect(net[idA].state.availability == .ranging)
        #expect(net[idA].state.reading?.directionNeedsCamera == false)
    }

    @Test func cameraRetryIsNotCountedAgainstTheRetryLimit() {
        let net = connected()
        net.event(idA, .invalidated(.cameraAssistanceUnavailable))
        net.tickAll()
        #expect(net.areRangingEachOther(idA, idB))

        // The usual three retries still follow, without the camera, before the attempt fails.
        // A second camera failure is an ordinary one.
        net.advance(by: 5)
        net.event(idA, .invalidated(.cameraAssistanceUnavailable))
        net.tickAll()
        #expect(net.areRangingEachOther(idA, idB))
        for _ in 0..<2 {
            net.advance(by: 5)
            net.event(idA, .invalidated(.other))
            net.tickAll()
            #expect(net.areRangingEachOther(idA, idB))
            #expect(net.radio(idA).begins.last?.cameraAssistance == false)
        }
        net.advance(by: 5)
        net.event(idA, .invalidated(.other))
        net.tickAll()
        #expect(net[idA].state == ended(idB, .sessionFailed))

        // A new attempt asks for the camera again.
        net.send(net[idA].start(friend: idB, now: net.now))
        #expect(net.radio(idA).begins.last?.cameraAssistance == true)
    }

    // MARK: Stale ranging events

    @Test func eventsFromAReplacedRadioSessionAreIgnored() {
        let net = connected()
        let oldGeneration = net.radio(idA).generation
        // B's session is invalidated; B offers again and A accepts with a fresh session.
        net.event(idB, .invalidated(.other))
        net.tickAll()
        #expect(net.areRangingEachOther(idA, idB))
        #expect(net.radio(idA).generation == oldGeneration + 1)
        let tokensA = net.radio(idA).tokensMade.count
        let offers = net.delivered(.offer).count

        // Events of A's old session were still queued; they reach A now.
        net.event(idA, .measurement(distanceMeters: 1, directionDegrees: nil), generation: oldGeneration)
        #expect(net[idA].state == searching(idB))
        net.event(idA, .invalidated(.other), generation: oldGeneration)
        net.event(idA, .invalidated(.permissionDenied), generation: oldGeneration)
        net.advance(by: 5)
        net.tickAll()
        #expect(net.delivered(.offer).count == offers)
        #expect(net.radio(idA).tokensMade.count == tokensA)
        #expect(net.areRangingEachOther(idA, idB))

        // Events of the live session still count.
        net.event(idA, .measurement(distanceMeters: 1, directionDegrees: nil))
        #expect(net[idA].state.availability == .ranging)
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
}
