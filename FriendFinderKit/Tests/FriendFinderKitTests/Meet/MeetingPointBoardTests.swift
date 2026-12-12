import Foundation
import Testing
@testable import FriendFinderKit

private let idA = FriendID(rawValue: 0x0000_0000_0000_00A1)
private let idB = FriendID(rawValue: 0x0000_0000_0000_00B2)
private let idC = FriendID(rawValue: 0x0000_0000_0000_00C3)
private let t0 = Date(timeIntervalSince1970: 1_797_076_800)
private let t0Millis: UInt64 = 1_797_076_800_000
private let hour: TimeInterval = 3600

private let bucharest = Coordinate(latitude: 44.4267674, longitude: 26.1025384)
private let sydney = Coordinate(latitude: -33.8567844, longitude: -151.2152967)

/// Always returns the same value: `.low` draws (almost) the low end of every range and
/// `.max` the high end. (Not 0: with a constant 0 the standard library's bounded draw never
/// ends.)
private struct FixedGenerator: RandomNumberGenerator {
    static let low: UInt64 = 1

    var value: UInt64
    mutating func next() -> UInt64 { value }
}

private func makeBoard(
    _ me: FriendID = idC, random: any RandomNumberGenerator = SplitMix64(seed: 7),
    config: MeetingPointConfig = .standard
) -> MeetingPointBoard {
    MeetingPointBoard(me: me, config: config, random: random)
}

/// A point packet `offset` seconds after t0.
private func point(
    _ setBy: FriendID, at offset: TimeInterval = 0, _ coordinate: Coordinate = bucharest, _ label: String = "Aici"
) -> MeetingPointPacket {
    MeetingPointPacket(setBy: setBy, setAtMillis: millis(offset), coordinate: coordinate, label: label)
}

private func tombstone(_ setBy: FriendID, at offset: TimeInterval) -> MeetingPointPacket {
    .cleared(setBy: setBy, setAtMillis: millis(offset))
}

private func millis(_ offset: TimeInterval) -> UInt64 {
    UInt64(Int64(t0Millis) + Int64((offset * 1000).rounded()))
}

private func at(_ offset: TimeInterval) -> Date { t0.addingTimeInterval(offset) }

/// A packet as it arrives from the wire.
private func overTheWire(_ packet: MeetingPointPacket) -> MeetingPointPacket {
    do {
        return try MeetingPointPacket(decoding: packet.encoded())
    } catch {
        Issue.record("a packet did not survive the wire")
        return packet
    }
}

private func receive(_ board: MeetingPointBoard, _ packet: MeetingPointPacket, from sender: FriendID? = nil, at offset: TimeInterval = 0)
    -> MeetingPointBoard.Outcome {
    board.handle(overTheWire(packet), sender: sender ?? packet.setBy, now: at(offset))
}

@Suite struct MeetingPointBoardTests {
    // MARK: Local actions

    @Test func setReturnsOnePacketAndABurst() throws {
        let board = makeBoard(idA)
        let out = board.set(coordinate: bucharest, label: "Poarta 3", now: t0)
        #expect(out.packets.count == 1)
        #expect(out.burst == MeetingPointBoard.Burst(count: 3, spacing: 1.5))
        #expect(out.burst?.copyDelays == [1.5, 3.0])
        let packet = try #require(out.packets.first)
        #expect(packet.setBy == idA)
        #expect(packet.setAtMillis == t0Millis)
        #expect(!packet.isCleared)
        #expect(packet.label == "Poarta 3")

        let current = try #require(board.current(now: at(10)))
        #expect(current.coordinate == bucharest)
        #expect(current.label == "Poarta 3")
        #expect(current.setBy == idA)
        #expect(current.isMine)
        #expect(current.setAt == t0)
        #expect(current.expiresAt == at(6 * hour))
        #expect(board.counters.sent == 1)
    }

    @Test func emptyLabelBecomesNil() throws {
        let board = makeBoard()
        _ = board.set(coordinate: bucharest, label: "  \n ", now: t0)
        #expect(try #require(board.current(now: t0)).label == nil)
        _ = board.set(coordinate: bucharest, label: nil, now: at(1))
        #expect(try #require(board.current(now: at(1))).label == nil)
    }

    @Test func currentIsWhatTheOthersSee() throws {
        let setterBoard = makeBoard(idA)
        let other = makeBoard(idB)
        let out = setterBoard.set(coordinate: Coordinate(latitude: 44.123456789, longitude: 26.987654321), label: "x", now: t0)
        _ = receive(other, try #require(out.packets.first), at: 1)
        let mine = try #require(setterBoard.current(now: at(1)))
        let theirs = try #require(other.current(now: at(1)))
        #expect(mine.coordinate == theirs.coordinate)
        #expect(mine.id == theirs.id)
        #expect(mine.isMine)
        #expect(!theirs.isMine)
    }

    @Test func idDependsOnSetterAndInstant() throws {
        let board = makeBoard()
        _ = receive(board, point(idA, at: 0))
        let first = try #require(board.current(now: t0))
        _ = receive(board, point(idA, at: 5))
        let second = try #require(board.current(now: t0))
        #expect(first.id != second.id)
        _ = receive(board, point(idB, at: 5))
        #expect(try #require(board.current(now: t0)).id != second.id)
    }

    @Test func setWithInvalidCoordinateChangesNothing() {
        let board = makeBoard()
        for bad in [Coordinate(latitude: 91, longitude: 0), Coordinate(latitude: 0, longitude: .nan)] {
            #expect(board.set(coordinate: bad, label: nil, now: t0) == .none)
        }
        #expect(board.current(now: t0) == nil)
        #expect(board.persisted == nil)
        #expect(board.counters.rejected == 2)
    }

    @Test func clearWithNothingCurrentSendsNothing() {
        let board = makeBoard(idA)
        #expect(board.clear(now: t0) == .none)
        // A tombstone is not a point to clear.
        _ = receive(board, tombstone(idB, at: 0))
        #expect(board.clear(now: at(1)) == .none)
        #expect(board.counters.sent == 0)
    }

    @Test func clearSendsATombstoneThatWins() throws {
        let board = makeBoard(idA)
        let setPacket = try #require(board.set(coordinate: bucharest, label: "x", now: t0).packets.first)
        let out = board.clear(now: t0) // same millisecond: still later
        let tomb = try #require(out.packets.first)
        #expect(tomb.isCleared)
        #expect(tomb.setAtMillis == setPacket.setAtMillis + 1)
        #expect(out.burst == .standard)
        #expect(board.current(now: t0) == nil)
        #expect(board.clear(now: at(1)) == .none)

        let other = makeBoard(idB)
        _ = receive(other, setPacket)
        #expect(receive(other, tomb) == .accepted(changed: true))
        #expect(other.current(now: t0) == nil)
    }

    @Test func settingAgainAfterClearingShowsThePoint() throws {
        let board = makeBoard(idA)
        _ = board.set(coordinate: bucharest, label: "a", now: t0)
        _ = board.clear(now: at(1))
        _ = board.set(coordinate: sydney, label: "b", now: at(2))
        #expect(try #require(board.current(now: at(2))).label == "b")
    }

    @Test func localSetBeatsANewerLookingRemoteWithASlowClock() throws {
        let board = makeBoard(idA)
        // Someone whose clock is 100 s ahead (inside the skew limit) set a point.
        #expect(receive(board, point(idB, at: 100), at: 0) == .accepted(changed: true))
        let out = board.set(coordinate: sydney, label: "mine", now: at(0))
        let packet = try #require(out.packets.first)
        #expect(packet.setAtMillis == millis(100) + 1)
        #expect(try #require(board.current(now: at(0))).isMine)

        // Another phone that held the remote point takes the local one.
        let other = makeBoard(idC)
        _ = receive(other, point(idB, at: 100))
        #expect(receive(other, packet, at: 1) == .accepted(changed: true))
        #expect(try #require(other.current(now: at(1))).label == "mine")
    }

    @Test func localSetBeatsATieOnTheSameMillisecond() throws {
        // idA is smaller than idB, so a remote record by idB at the same millisecond would win a tie.
        let board = makeBoard(idA)
        _ = receive(board, point(idB, at: 0))
        let packet = try #require(board.set(coordinate: sydney, label: nil, now: t0).packets.first)
        #expect(packet.setAtMillis == t0Millis + 1)
    }

    // MARK: Ordering

    @Test func newerSetAtReplaces() throws {
        let board = makeBoard()
        #expect(receive(board, point(idA, at: 0, bucharest, "one")) == .accepted(changed: true))
        #expect(receive(board, point(idB, at: 1, sydney, "two")) == .accepted(changed: true))
        #expect(try #require(board.current(now: t0)).label == "two")
        #expect(receive(board, point(idA, at: 0.5, bucharest, "late")) == .stale)
        #expect(try #require(board.current(now: t0)).label == "two")
    }

    @Test func tieOnSetAtGoesToTheGreaterSetter() throws {
        let board = makeBoard()
        _ = receive(board, point(idB, at: 3, bucharest, "b"))
        #expect(receive(board, point(idA, at: 3, sydney, "a")) == .stale)
        #expect(receive(board, point(idC, at: 3, sydney, "c")) == .accepted(changed: true))
        #expect(try #require(board.current(now: t0)).label == "c")
        // Bytes are compared from the first, so 0x0100... is greater than 0x00FF....
        let big = FriendID(rawValue: 0x0100_0000_0000_0000)
        let small = FriendID(rawValue: 0x00FF_FFFF_FFFF_FFFF)
        let other = makeBoard()
        _ = receive(other, point(small, at: 0))
        #expect(receive(other, point(big, at: 0)) == .accepted(changed: true))
        #expect(receive(other, point(small, at: 0)) == .stale)
    }

    @Test func sameSetterAndInstantIsADuplicate() {
        let board = makeBoard()
        #expect(receive(board, point(idA, at: 2)) == .accepted(changed: true))
        #expect(receive(board, point(idA, at: 2)) == .duplicate)
        // The same record, sent again by someone else.
        #expect(receive(board, point(idA, at: 2), from: idB) == .duplicate)
        #expect(board.counters.accepted == 1)
        #expect(board.counters.duplicates == 2)
    }

    @Test func anyMemberMayCarryARecordSetByAnother() throws {
        let board = makeBoard(idC)
        #expect(receive(board, point(idA, at: 0), from: idB) == .accepted(changed: true))
        #expect(try #require(board.current(now: t0)).setBy == idA)
    }

    // MARK: Tombstones

    @Test func tombstoneBlocksResurrection() throws {
        let board = makeBoard()
        _ = receive(board, point(idA, at: 0))
        #expect(receive(board, tombstone(idA, at: 5), at: 5) == .accepted(changed: true))
        #expect(board.current(now: at(5)) == nil)
        // An old copy of the point turns up again, from any member.
        #expect(receive(board, point(idA, at: 0), from: idB, at: 60) == .stale)
        #expect(board.current(now: at(60)) == nil)
        // The tombstone is still held and sent again.
        let sent = board.tick(now: at(60 + 80))
        #expect(sent.first?.isCleared == true)
        // A newer point after the tombstone shows.
        #expect(receive(board, point(idB, at: 10), at: 10) == .accepted(changed: true))
        #expect(board.current(now: at(10)) != nil)
    }

    @Test func tombstoneAgainstNothingChangesNothingVisible() {
        let board = makeBoard()
        #expect(receive(board, tombstone(idA, at: 5)) == .accepted(changed: false))
        #expect(receive(board, tombstone(idB, at: 6)) == .accepted(changed: false))
        #expect(receive(board, point(idA, at: 0)) == .stale)
        #expect(board.current(now: t0) == nil)
    }

    @Test func tombstoneIsKeptUntilItExpires() {
        let board = makeBoard(idC, random: FixedGenerator(value: FixedGenerator.low))
        _ = receive(board, point(idA, at: 0))
        _ = receive(board, tombstone(idA, at: 10))
        // The point itself has expired; the tombstone has not, and is still sent again.
        let sent = board.tick(now: at(6 * hour + 5))
        #expect(sent.count == 1)
        #expect(sent.first?.isCleared == true)
        #expect(board.persisted != nil)
        // After the tombstone expires too, the board is empty.
        #expect(board.tick(now: at(6 * hour + 11)).isEmpty)
        #expect(board.persisted == nil)
    }

    // MARK: Lifetime

    @Test func pointExpiresSixHoursAfterSetAt() throws {
        let board = makeBoard()
        _ = receive(board, point(idA, at: -60), at: 0)
        #expect(board.current(now: at(6 * hour - 61)) != nil)
        #expect(board.current(now: at(6 * hour - 60)) == nil) // exactly at expiry
        #expect(board.persisted != nil) // not dropped until a tick
        #expect(board.tick(now: at(6 * hour - 60)).isEmpty)
        #expect(board.persisted == nil)
    }

    @Test func expiredRecordIsNeverAccepted() {
        let board = makeBoard()
        let tooOld = point(idA, at: -6 * hour - 1)
        #expect(receive(board, tooOld) == .rejected(.expired))
        #expect(receive(board, point(idA, at: -6 * hour)) == .rejected(.expired))
        #expect(receive(board, point(idA, at: -6 * hour + 1)) == .accepted(changed: true))
        #expect(board.counters.rejected == 2)
    }

    @Test func expiredHeldRecordMakesRoomForAnOlderOne() throws {
        let board = makeBoard()
        _ = receive(board, point(idA, at: 100), at: 100)
        // Much later the held record is gone, so a record older than it is judged on its own.
        let later = 6 * hour + 150
        #expect(receive(board, point(idB, at: later - 10), at: later) == .accepted(changed: true))
    }

    @Test func futureSkewIsTheSameAsTheGroupRule() {
        let board = makeBoard()
        #expect(MeetingPointConfig.standard.maxFutureSkew == 120)
        #expect(receive(board, point(idA, at: 121)) == .rejected(.fromTheFuture))
        #expect(receive(board, point(idA, at: 120.5)) == .rejected(.fromTheFuture))
        #expect(receive(board, point(idA, at: 120)) == .accepted(changed: true))
        let huge = MeetingPointPacket(setBy: idB, setAtMillis: .max, coordinate: bucharest, label: "")
        #expect(receive(board, huge) == .rejected(.fromTheFuture))
    }

    @Test func invalidCoordinateIsRejected() {
        let board = makeBoard()
        let bad = MeetingPointPacket(setBy: idA, setAtMillis: t0Millis, coordinate: Coordinate(latitude: 95, longitude: 0), label: "")
        #expect(board.handle(bad, sender: idA, now: t0) == .rejected(.invalidCoordinate))
        #expect(board.current(now: t0) == nil)
    }

    // MARK: Re-announcement

    @Test func reannouncesAfterTheIntervalWithJitter() throws {
        for (value, early, late) in [(FixedGenerator.low, 47.0, 49.0), (UInt64.max, 71.0, 73.0)] {
            let board = makeBoard(idA, random: FixedGenerator(value: value))
            _ = board.set(coordinate: bucharest, label: "x", now: t0)
            #expect(board.tick(now: at(1)).isEmpty)
            #expect(board.tick(now: at(early)).isEmpty)
            let sent = board.tick(now: at(late))
            #expect(sent.count == 1)
            #expect(sent.first?.label == "x")
            #expect(sent.first?.setAtMillis == t0Millis)
            // Counted from that send.
            #expect(board.tick(now: at(late + early - 1)).isEmpty)
            #expect(board.tick(now: at(late + late)).count == 1)
            #expect(board.counters.sent == 3)
        }
    }

    @Test func jitterStaysWithinTwentyPercent() {
        let board = makeBoard(idA, random: SplitMix64(seed: 99))
        _ = board.set(coordinate: bucharest, label: nil, now: t0)
        var last = t0
        var gaps: [TimeInterval] = []
        var now = t0
        for _ in 0..<12_000 where gaps.count < 100 {
            now = now.addingTimeInterval(1)
            if !board.tick(now: now).isEmpty {
                gaps.append(now.timeIntervalSince(last))
                last = now
            }
        }
        #expect(gaps.count == 100)
        #expect(gaps.allSatisfy { $0 >= 48 - 0.001 && $0 <= 72 + 1.001 })
        #expect(Set(gaps).count > 5)
    }

    @Test func hearingTheRecordResetsTheTimer() {
        let board = makeBoard(idC, random: FixedGenerator(value: FixedGenerator.low)) // 48 s
        _ = receive(board, point(idA, at: 0), at: 0)
        // Another phone sends the same record at 40 s: this phone stays quiet until 40 + 48.
        #expect(receive(board, point(idA, at: 0), from: idB, at: 40) == .duplicate)
        #expect(board.tick(now: at(49)).isEmpty)
        #expect(board.tick(now: at(87)).isEmpty)
        #expect(board.tick(now: at(89)).count == 1)
    }

    @Test func hearingAnotherRecordLeavesTheTimerAlone() {
        let board = makeBoard(idC, random: FixedGenerator(value: FixedGenerator.low))
        _ = receive(board, point(idB, at: 10), at: 10)
        // An older record from a phone that is behind is not "the same record".
        #expect(receive(board, point(idA, at: 0), at: 40) == .stale)
        #expect(board.tick(now: at(59)).count == 1) // 10 + 48
    }

    @Test func acceptingARecordStartsAFreshInterval() {
        let board = makeBoard(idC, random: FixedGenerator(value: FixedGenerator.low))
        _ = receive(board, point(idA, at: 0), at: 0)
        _ = receive(board, point(idB, at: 30), at: 30)
        #expect(board.tick(now: at(49)).isEmpty)
        #expect(board.tick(now: at(79)).count == 1)
    }

    @Test func aGroupInRangeSendsFarFewerThanOneCopyEach() {
        // Five phones hear one another; each hears a send at once. Over ten minutes they send
        // about one record a minute between them, not five.
        let boards = (1...5).map { makeBoard(FriendID(rawValue: UInt64($0)), random: SplitMix64(seed: UInt64($0) &* 1000)) }
        let first = boards[0].set(coordinate: bucharest, label: nil, now: t0).packets[0]
        for board in boards.dropFirst() { _ = board.handle(first, sender: first.setBy, now: t0) }
        var sends = 0
        var now = t0
        while now < at(600) {
            now = now.addingTimeInterval(0.5)
            for (index, board) in boards.enumerated() {
                for packet in board.tick(now: now) {
                    sends += 1
                    for (other, receiver) in boards.enumerated() where other != index {
                        _ = receiver.handle(packet, sender: packet.setBy, now: now)
                    }
                }
            }
        }
        #expect(sends >= 8)
        #expect(sends <= 15)
    }

    @Test func nothingToSendWithoutARecord() {
        let board = makeBoard()
        #expect(board.tick(now: at(1000)).isEmpty)
        #expect(!board.memberAppeared(now: at(1000)))
    }

    @Test func restoredRecordIsSentAgainOneIntervalAfterTheFirstTick() throws {
        let original = makeBoard(idA)
        _ = original.set(coordinate: bucharest, label: "x", now: t0)
        let restored = MeetingPointBoard(me: idA, restoring: original.persisted, random: FixedGenerator(value: FixedGenerator.low))
        #expect(restored.tick(now: at(500)).isEmpty) // starts counting
        #expect(restored.tick(now: at(500 + 47)).isEmpty)
        #expect(restored.tick(now: at(500 + 49)).count == 1)
    }

    // MARK: Member appeared

    @Test func memberAppearedSendsAfterOneToThreeSeconds() {
        for (value, due) in [(FixedGenerator.low, 1.0), (UInt64.max, 3.0)] {
            let board = makeBoard(idC, random: FixedGenerator(value: value))
            _ = receive(board, point(idA, at: 0))
            #expect(board.memberAppeared(now: at(10)))
            #expect(board.tick(now: at(10)).isEmpty)
            #expect(board.tick(now: at(10 + due - 0.1)).isEmpty)
            #expect(board.tick(now: at(10 + due + 0.1)).count == 1)
            // One only; the periodic timer now counts from that send.
            #expect(board.tick(now: at(10 + due + 0.2)).isEmpty)
        }
    }

    @Test func memberAppearedWindowIsOneToThreeForAnyDraw() {
        for seed in 0..<50 {
            let board = makeBoard(idC, random: SplitMix64(seed: UInt64(seed)))
            _ = receive(board, point(idA, at: 0))
            _ = board.memberAppeared(now: at(10))
            #expect(board.tick(now: at(10.999)).isEmpty)
            #expect(board.tick(now: at(13.001)).count == 1)
        }
    }

    @Test func memberAppearedIsRateLimited() {
        let board = makeBoard(idC, random: FixedGenerator(value: FixedGenerator.low))
        _ = receive(board, point(idA, at: 0))
        #expect(board.memberAppeared(now: at(10)))
        #expect(!board.memberAppeared(now: at(10.5))) // one already waiting
        #expect(board.tick(now: at(11.5)).count == 1)
        #expect(!board.memberAppeared(now: at(12))) // less than 10 s after the first
        #expect(!board.memberAppeared(now: at(19.9)))
        #expect(board.memberAppeared(now: at(20)))
        #expect(board.tick(now: at(21.1)).count == 1)
    }

    @Test func memberAppearedWithATombstoneSendsTheTombstone() {
        let board = makeBoard(idC, random: FixedGenerator(value: FixedGenerator.low))
        _ = receive(board, tombstone(idA, at: 0))
        #expect(board.memberAppeared(now: at(5)))
        #expect(board.tick(now: at(6.1)).first?.isCleared == true)
    }

    @Test func memberAppearedSurvivesAClockJumpBack() {
        let board = makeBoard(idC, random: FixedGenerator(value: FixedGenerator.low))
        _ = receive(board, point(idA, at: 0))
        #expect(board.memberAppeared(now: at(100)))
        _ = board.tick(now: at(102))
        #expect(board.memberAppeared(now: at(50)))
    }

    // MARK: Persistence

    @Test func persistenceRoundTrip() throws {
        let board = makeBoard(idA)
        #expect(board.persisted == nil)
        _ = board.set(coordinate: sydney, label: "Fântâna 🙂", now: t0)
        let data = try #require(board.persisted)
        let restored = MeetingPointBoard(me: idA, restoring: data)
        #expect(restored.current(now: at(5)) == board.current(now: at(5)))
        #expect(restored.persisted == data)
        // The restored record still orders against newer and older ones.
        #expect(receive(restored, point(idB, at: -1)) == .stale)
        #expect(receive(restored, point(idB, at: 1)) == .accepted(changed: true))
    }

    @Test func persistenceKeepsTombstones() throws {
        let board = makeBoard(idA)
        _ = receive(board, tombstone(idB, at: 5))
        let restored = MeetingPointBoard(me: idA, restoring: board.persisted)
        #expect(restored.current(now: t0) == nil)
        #expect(receive(restored, point(idB, at: 4)) == .stale)
    }

    @Test func persistenceOfExpiredRecordIsDroppedOnUse() throws {
        let board = makeBoard(idA)
        _ = board.set(coordinate: bucharest, label: nil, now: t0)
        let restored = MeetingPointBoard(me: idC, restoring: board.persisted)
        #expect(restored.current(now: at(6 * hour)) == nil)
        #expect(restored.current(now: at(60))?.isMine == false)
        #expect(restored.tick(now: at(6 * hour)).isEmpty)
        #expect(restored.persisted == nil)
    }

    @Test func unreadableStorageGivesAnEmptyBoard() {
        let valid = makeBoard(idA)
        _ = valid.set(coordinate: bucharest, label: nil, now: t0)
        let good = String(decoding: valid.persisted ?? Data(), as: UTF8.self)
        let inputs: [Data?] = [
            nil, Data(), Data("not json".utf8), Data("{}".utf8),
            Data(good.replacingOccurrences(of: "\"version\":1", with: "\"version\":2").utf8),
            Data(good.replacingOccurrences(of: "\"latitudeE7\":444267674", with: "\"latitudeE7\":2000000000").utf8)
        ]
        for input in inputs {
            let board = MeetingPointBoard(me: idA, restoring: input)
            #expect(board.current(now: t0) == nil)
            #expect(board.persisted == nil)
        }
        // The edited input above is otherwise valid.
        #expect(MeetingPointBoard(me: idA, restoring: valid.persisted).current(now: t0) != nil)
    }

    // MARK: Reset and counters

    @Test func resetForgetsEverything() {
        let board = makeBoard(idA, random: FixedGenerator(value: FixedGenerator.low))
        _ = board.set(coordinate: bucharest, label: "x", now: t0)
        #expect(board.memberAppeared(now: at(1)))
        board.reset()
        #expect(board.current(now: at(2)) == nil)
        #expect(board.persisted == nil)
        #expect(board.tick(now: at(500)).isEmpty)
        #expect(board.counters == MeetingPointBoard.Counters())
        // The rate limit is forgotten too.
        _ = receive(board, point(idB, at: 0))
        #expect(board.memberAppeared(now: at(3)))
        #expect(receive(board, point(idB, at: -1)) == .stale)
    }

    @Test func countersCountEachOutcome() {
        let board = makeBoard(idC, random: FixedGenerator(value: FixedGenerator.low))
        _ = receive(board, point(idA, at: 1)) // accepted
        _ = receive(board, point(idA, at: 1)) // duplicate
        _ = receive(board, point(idA, at: 0)) // stale
        _ = receive(board, point(idB, at: 500)) // rejected: future
        _ = board.set(coordinate: bucharest, label: nil, now: t0) // accepted + sent
        _ = board.tick(now: at(60)) // sent
        #expect(board.counters == MeetingPointBoard.Counters(accepted: 2, duplicates: 1, stale: 1, rejected: 1, sent: 2))
    }

    // MARK: Convergence

    /// Every packet that three phones produce by setting and clearing, delivered to an
    /// observer in every order, leaves the observer with the record that wins the ordering.
    @Test func everyDeliveryOrderConverges() throws {
        let a = makeBoard(idA)
        let b = makeBoard(idB)
        let c = makeBoard(idC)
        var packets: [MeetingPointPacket] = []
        packets += a.set(coordinate: bucharest, label: "a1", now: at(0)).packets
        packets += b.set(coordinate: sydney, label: "b1", now: at(0)).packets   // same millisecond as a1
        packets += a.clear(now: at(5)).packets                                  // tombstone by a
        packets += c.set(coordinate: bucharest, label: "c1", now: at(5)).packets // same millisecond as the tombstone
        packets += b.set(coordinate: sydney, label: "b2", now: at(5)).packets   // same millisecond again, b > a
        #expect(packets.count == 5)

        // The winner: setAt 5 s, and among those the greatest setter, idC (a's tombstone is idA, b2 is idB).
        let expectedLabel = "c1"
        var seen = Set<[Int]>()
        var orders = 0
        for order in permutations(Array(packets.indices)) {
            orders += 1
            for repeated in [false, true] {
                let observer = makeBoard(FriendID(rawValue: 0xEE))
                var sequence = order.map { packets[$0] }
                if repeated { sequence += sequence.reversed() } // everything heard twice
                for packet in sequence { _ = receive(observer, packet, from: idB, at: 6) }
                #expect(observer.current(now: at(6))?.label == expectedLabel)
                seen.insert(order)
            }
        }
        #expect(orders == 120)
        #expect(seen.count == 120)
    }

    @Test func everyOrderEndsWithTheSameStoredRecord() throws {
        let packets: [MeetingPointPacket] = [
            point(idA, at: 0, bucharest, "a"), point(idB, at: 2, sydney, "b"),
            tombstone(idC, at: 2), point(idA, at: 1, sydney, "c"), tombstone(idA, at: 3)
        ]
        var results = Set<Data>()
        for order in permutations(Array(packets.indices)) {
            let observer = makeBoard(FriendID(rawValue: 0xEE))
            for index in order { _ = receive(observer, packets[index], at: 4) }
            results.insert(try #require(observer.persisted))
            #expect(observer.current(now: at(4)) == nil)
        }
        #expect(results.count == 1)
    }

    @Test func twoBoardsExchangingPacketsConverge() throws {
        let orders: [[Int]] = [[0, 1], [1, 0]]
        for order in orders {
            let x = makeBoard(idA)
            let y = makeBoard(idB)
            // Both set at the same millisecond, before they hear each other.
            let fromX = try #require(x.set(coordinate: bucharest, label: "x", now: t0).packets.first)
            let fromY = try #require(y.set(coordinate: sydney, label: "y", now: t0).packets.first)
            for index in order {
                if index == 0 { _ = receive(y, fromX, at: 1) } else { _ = receive(x, fromY, at: 1) }
            }
            // Then they keep sending each other whatever their timers say.
            for second in stride(from: 2.0, through: 200, by: 1) {
                for packet in x.tick(now: at(second)) { _ = receive(y, packet, at: second) }
                for packet in y.tick(now: at(second)) { _ = receive(x, packet, at: second) }
            }
            #expect(x.persisted == y.persisted)
            #expect(x.current(now: at(200))?.label == "y") // idB > idA wins the tie
            #expect(x.current(now: at(200))?.id == y.current(now: at(200))?.id)
            #expect(x.current(now: at(200))?.isMine == false)
            #expect(y.current(now: at(200))?.isMine == true)
        }
    }

    @Test func aLateJoinerGetsTheRecordFromAnyMember() throws {
        let setter = makeBoard(idA, random: FixedGenerator(value: FixedGenerator.low))
        let helper = makeBoard(idB, random: FixedGenerator(value: FixedGenerator.low))
        let late = makeBoard(idC)
        let first = try #require(setter.set(coordinate: bucharest, label: "x", now: t0).packets.first)
        _ = receive(helper, first, at: 1)
        // The setter has gone away. The helper hears of a new member and sends the record.
        #expect(helper.memberAppeared(now: at(1000)))
        let resend = helper.tick(now: at(1002))
        #expect(resend.count == 1)
        #expect(receive(late, try #require(resend.first), from: idB, at: 1002) == .accepted(changed: true))
        #expect(late.current(now: at(1002))?.setBy == idA)
    }
}

/// Behaviour found by review: what a heard record cancels, and what storage may hold.
@Suite struct MeetingPointBoardReviewTests {
    private func storage(
        setAtMillis: UInt64, latitudeE7: Int32 = 444_267_674, longitudeE7: Int32 = 261_025_384
    ) -> Data {
        Data("""
        {"record":{"isCleared":false,"label":"x","latitudeE7":\(latitudeE7),"longitudeE7":\(longitudeE7),\
        "setAtMillis":\(setAtMillis),"setBy":161},"version":1}
        """.utf8)
    }

    @Test func aCopyHeardAwayFromBluetoothLeavesTheTimerAndAskedSendsAlone() {
        let board = makeBoard(idC, random: FixedGenerator(value: FixedGenerator.low)) // 48 s
        #expect(board.handle(overTheWire(point(idA, at: 0)), sender: idA, now: at(0), hearingCountsAsSending: false)
            == .accepted(changed: true))
        // Restored-style schedule: the first tick starts the interval; a copy heard on the
        // internet at 40 s does not push it back.
        #expect(board.tick(now: at(1)).isEmpty)
        #expect(board.handle(overTheWire(point(idA, at: 0)), sender: idB, now: at(40), hearingCountsAsSending: false)
            == .duplicate)
        #expect(board.tick(now: at(48.5)).isEmpty)
        #expect(board.tick(now: at(49.5)).count == 1) // 1 + 48, not 40 + 48
        // A send asked for by memberAppeared survives such a copy, too.
        #expect(board.memberAppeared(now: at(300)))
        #expect(board.handle(overTheWire(point(idA, at: 0)), sender: idB, now: at(300.5), hearingCountsAsSending: false)
            == .duplicate)
        #expect(board.tick(now: at(303.1)).count == 1)
    }

    @Test func hearingTheRecordCancelsASendAskedByMemberAppeared() {
        let board = makeBoard(idC, random: FixedGenerator(value: FixedGenerator.low))
        _ = receive(board, point(idA, at: 0))
        #expect(board.memberAppeared(now: at(300)))
        // Someone else sends the same record before this phone's turn: it covered the newcomer.
        #expect(receive(board, point(idA, at: 0), from: idB, at: 300.5) == .duplicate)
        #expect(board.tick(now: at(302)).isEmpty)
        #expect(board.tick(now: at(303.5)).isEmpty)
    }

    @Test func hearingANewerRecordAlsoCancelsASendAskedByMemberAppeared() {
        let board = makeBoard(idC, random: FixedGenerator(value: FixedGenerator.low))
        _ = receive(board, point(idA, at: 0))
        #expect(board.memberAppeared(now: at(300)))
        #expect(receive(board, point(idB, at: 299), at: 300.5) == .accepted(changed: true))
        #expect(board.tick(now: at(302)).isEmpty)
    }

    @Test func aStaleCopyDoesNotCancelASendAskedByMemberAppeared() {
        let board = makeBoard(idC, random: FixedGenerator(value: FixedGenerator.low))
        _ = receive(board, point(idA, at: 10))
        #expect(board.memberAppeared(now: at(300)))
        #expect(receive(board, point(idA, at: 0), at: 300.5) == .stale)
        #expect(board.tick(now: at(302)).count == 1)
    }

    @Test func aCrowdThatHearsEachOtherSendsOneCopyAfterANewLink() {
        let boards = (0..<10).map { index in
            makeBoard(FriendID(rawValue: UInt64(0x100 + index)), random: SplitMix64(seed: UInt64(index + 1)))
        }
        for board in boards { _ = receive(board, point(idA, at: 0)) }
        for board in boards { board.memberAppeared(now: at(300)) }
        var sent = 0
        var step = 0.0
        while step <= 5 {
            let now = at(300 + step)
            for (index, board) in boards.enumerated() {
                for packet in board.tick(now: now) {
                    sent += 1
                    // Heard by the others one second later.
                    for (other, receiver) in boards.enumerated() where other != index {
                        _ = receiver.handle(packet, sender: idA, now: now.addingTimeInterval(1))
                    }
                }
            }
            step += 0.25
        }
        #expect(sent <= 2)
    }

    @Test func aRestoredRecordFarInTheFutureIsDroppedAndDoesNotBlockNewerPoints() {
        let board = MeetingPointBoard(me: idC, restoring: storage(setAtMillis: t0Millis + UInt64(5 * hour * 1000)))
        #expect(board.current(now: t0) == nil)
        #expect(receive(board, point(idA, at: 0)) == .accepted(changed: true))
        #expect(board.current(now: t0)?.setBy == idA)
    }

    @Test func aHeldRecordThatTheClockLeftBehindIsDropped() {
        let board = makeBoard(idC)
        _ = receive(board, point(idA, at: 100)) // 100 s ahead of a phone at t0: allowed
        #expect(board.current(now: t0) != nil)
        // The clock is corrected by hours: the record is now far ahead of it.
        let earlier = at(-3 * hour)
        #expect(board.current(now: earlier) == nil)
        #expect(board.tick(now: earlier).isEmpty)
        #expect(board.persisted == nil)
    }

    @Test func extremeStoredCoordinatesAreRefused() {
        for (lat, lon) in [(Int32.min, Int32(0)), (Int32(0), Int32.min), (Int32.max, 0), (0, Int32.max)] {
            let board = MeetingPointBoard(me: idC, restoring: storage(setAtMillis: t0Millis, latitudeE7: lat, longitudeE7: lon))
            #expect(board.current(now: t0) == nil)
            #expect(board.persisted == nil)
        }
        let edge = MeetingPointBoard(
            me: idC, restoring: storage(setAtMillis: t0Millis, latitudeE7: -900_000_000, longitudeE7: -1_800_000_000)
        )
        #expect(edge.current(now: t0) != nil)
    }

    @Test func aStoredSetAtBeyondAnyDateDoesNotCrash() {
        let board = MeetingPointBoard(me: idC, restoring: storage(setAtMillis: UInt64.max))
        #expect(board.current(now: t0)?.id == nil)
        #expect(board.persisted == nil)
    }

    @Test func aMeetingPointIdSurvivesDatesThatAreNotReal() {
        let coordinate = Coordinate(latitude: 1, longitude: 1)
        for seconds in [Double.nan, .infinity, -.infinity, 1e300, -1e300] {
            let point = MeetingPoint(
                coordinate: coordinate, label: nil, setBy: idA, isMine: false,
                setAt: Date(timeIntervalSince1970: seconds), expiresAt: t0
            )
            #expect(!point.id.isEmpty)
        }
        let normal = MeetingPoint(coordinate: coordinate, label: nil, setBy: idA, isMine: false, setAt: t0, expiresAt: t0)
        #expect(normal.id.hasSuffix("-\(t0Millis)"))
    }
}

/// All orderings of `items`.
private func permutations<T>(_ items: [T]) -> [[T]] {
    guard items.count > 1 else { return [items] }
    var result: [[T]] = []
    for (index, item) in items.enumerated() {
        var rest = items
        rest.remove(at: index)
        for tail in permutations(rest) { result.append([item] + tail) }
    }
    return result
}
