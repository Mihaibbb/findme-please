import Foundation
import Testing
@testable import FriendFinderKit

@Suite struct BorrowRuleTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let here = Coordinate(latitude: 44.4267674, longitude: 26.1025384)
    private let ana = FriendID(rawValue: 1)
    private let bogdan = FriendID(rawValue: 2)

    private func ownFix(accuracy: Double = 10, age: TimeInterval = 1) -> LocationFix {
        LocationFix(coordinate: here, accuracyMeters: accuracy, timestamp: now.addingTimeInterval(-age))
    }

    private func proximity(_ band: ProximityBand, upper: Double = 4) -> FriendProximity {
        FriendProximity(band: band, estimatedMeters: upper / 2, lowerMeters: upper / 4, upperMeters: upper, updatedAt: now)
    }

    private func candidate(
        _ id: FriendID, accuracy: UInt8? = 8, age: TimeInterval = 2, band: ProximityBand = .veryClose, upper: Double = 4
    ) -> BorrowRule.Candidate {
        BorrowRule.Candidate(
            id: id,
            fix: PositionPacket.Fix(time: now.addingTimeInterval(-age), coordinate: here, accuracyMeters: accuracy),
            proximity: proximity(band, upper: upper)
        )
    }

    @Test func noFixAtAllIsPoor() {
        #expect(BorrowRule.ownFixIsPoor(nil, now: now))
    }

    @Test func aFixOlderThanThirtySecondsIsPoor() {
        #expect(!BorrowRule.ownFixIsPoor(ownFix(age: 30), now: now))
        #expect(BorrowRule.ownFixIsPoor(ownFix(age: 31), now: now))
    }

    @Test func aFixWorseThanOneHundredMetersIsPoor() {
        #expect(!BorrowRule.ownFixIsPoor(ownFix(accuracy: 100), now: now))
        #expect(BorrowRule.ownFixIsPoor(ownFix(accuracy: 101), now: now))
        #expect(BorrowRule.ownFixIsPoor(ownFix(accuracy: .infinity), now: now))
    }

    @Test func aGoodFriendHeardVeryCloseLendsHisPosition() throws {
        let borrowed = try #require(BorrowRule.choose(candidates: [candidate(ana)], current: nil, now: now))
        #expect(borrowed.donor == ana)
        #expect(borrowed.coordinate == here)
        // 8 m plus the band's upper bound of 4 m, but never below 31 m.
        #expect(borrowed.accuracyMeters == 31)
        #expect(borrowed.fixTime == now.addingTimeInterval(-2))
    }

    @Test func theAccuracyIsTheFriendsPlusTheBandsUpperBound() throws {
        let borrowed = try #require(BorrowRule.choose(candidates: [candidate(ana, accuracy: 30, upper: 12)], current: nil, now: now))
        #expect(borrowed.accuracyMeters == 42)
    }

    @Test func aBorrowedPositionIsNeverMoreAccurateThanADonorCanBe() throws {
        // At least 31 m: a borrower's own position fails the donor test, so there are no chains.
        let borrowed = try #require(BorrowRule.choose(candidates: [candidate(ana, accuracy: 3, upper: 1)], current: nil, now: now))
        #expect(borrowed.accuracyMeters >= BorrowRule.donorMaxAccuracy + 1)
        let lent = candidate(bogdan, accuracy: UInt8(borrowed.accuracyMeters))
        #expect(BorrowRule.choose(candidates: [lent], current: nil, now: now) == nil)
    }

    @Test func aDonorWithAnUnknownOrPoorAccuracyIsRefused() {
        #expect(BorrowRule.choose(candidates: [candidate(ana, accuracy: nil)], current: nil, now: now) == nil)
        #expect(BorrowRule.choose(candidates: [candidate(ana, accuracy: 31)], current: nil, now: now) == nil)
        #expect(BorrowRule.choose(candidates: [candidate(ana, accuracy: 30)], current: nil, now: now) != nil)
    }

    @Test func aDonorFixOlderThanThirtySecondsIsRefused() {
        #expect(BorrowRule.choose(candidates: [candidate(ana, age: 31)], current: nil, now: now) == nil)
        #expect(BorrowRule.choose(candidates: [candidate(ana, age: 30)], current: nil, now: now) != nil)
    }

    @Test func aDonorFixFromTheFutureIsRefusedBeyondTheClockTolerance() {
        #expect(BorrowRule.choose(candidates: [candidate(ana, age: -5)], current: nil, now: now) != nil)
        #expect(BorrowRule.choose(candidates: [candidate(ana, age: -60)], current: nil, now: now) == nil)
    }

    @Test func aFriendFartherThanVeryCloseIsRefused() {
        #expect(BorrowRule.choose(candidates: [candidate(ana, band: .touching)], current: nil, now: now) != nil)
        #expect(BorrowRule.choose(candidates: [candidate(ana, band: .close)], current: nil, now: now) == nil)
        #expect(BorrowRule.choose(candidates: [candidate(ana, band: .inRange)], current: nil, now: now) == nil)
    }

    @Test func theClosestBandThenTheBestAccuracyThenTheLowestIDWins() throws {
        #expect(try #require(BorrowRule.choose(candidates: [candidate(ana, band: .veryClose), candidate(bogdan, band: .touching)], current: nil, now: now)).donor == bogdan)
        #expect(try #require(BorrowRule.choose(candidates: [candidate(ana, accuracy: 20), candidate(bogdan, accuracy: 5)], current: nil, now: now)).donor == bogdan)
        #expect(try #require(BorrowRule.choose(candidates: [candidate(bogdan), candidate(ana)], current: nil, now: now)).donor == ana)
    }

    @Test func theDonorInUseIsKeptWhileItStillQualifies() throws {
        let both = [candidate(ana, band: .veryClose), candidate(bogdan, band: .touching)]
        #expect(try #require(BorrowRule.choose(candidates: both, current: ana, now: now)).donor == ana)
        let gone = [candidate(ana, band: .close), candidate(bogdan, band: .touching)]
        #expect(try #require(BorrowRule.choose(candidates: gone, current: ana, now: now)).donor == bogdan)
    }

    @Test func noCandidateMeansNothingToBorrow() {
        #expect(BorrowRule.choose(candidates: [], current: nil, now: now) == nil)
    }
}
