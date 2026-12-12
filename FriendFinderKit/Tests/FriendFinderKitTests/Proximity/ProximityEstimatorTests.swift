import Foundation
import Testing
@testable import FriendFinderKit

@Suite struct ProximityEstimatorTests {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    /// Feeds `count` readings of `rssi`, 0.5 s apart from `start`; returns the time of the last one.
    @discardableResult
    private func feed(_ estimator: inout ProximityEstimator, _ rssi: Int, count: Int = 12, from start: Date) -> Date {
        var at = start
        for index in 0..<count {
            at = start.addingTimeInterval(Double(index) * 0.5)
            estimator.add(rssi: rssi, at: at)
        }
        return at
    }

    @Test func theReferenceStrengthIsOneMeter() {
        let config = ProximityConfig.standard
        #expect(abs(config.distance(forRSSI: -59) - 1) < 1e-9)
        #expect(abs(config.rssi(atDistance: 1) - -59) < 1e-9)
        // 20 dB weaker with exponent 2.2: 10^(20/22) = 8.1 m.
        #expect(abs(config.distance(forRSSI: -79) - 8.1) < 0.1)
    }

    @Test func noReadingMeansNoProximity() {
        let estimator = ProximityEstimator()
        #expect(estimator.proximity(at: t0) == nil)
        #expect(estimator.lastReadingAt == nil)
    }

    @Test func aStrongSignalIsTouching() throws {
        var estimator = ProximityEstimator()
        let last = feed(&estimator, -55, from: t0)
        let proximity = try #require(estimator.proximity(at: last))
        #expect(proximity.band == .touching)
        #expect(proximity.estimatedMeters < 1)
        #expect(proximity.updatedAt == last)
    }

    @Test(arguments: [
        (-55, ProximityBand.touching), (-65, .veryClose), (-74, .close), (-83, .near), (-95, .inRange)
    ]) func bandsFollowTheModel(rssi: Int, band: ProximityBand) throws {
        var estimator = ProximityEstimator()
        let last = feed(&estimator, rssi, from: t0)
        #expect(try #require(estimator.proximity(at: last)).band == band)
    }

    @Test func theBoundsBracketTheEstimateByTheConfiguredUncertainty() throws {
        var estimator = ProximityEstimator()
        let last = feed(&estimator, -74, from: t0)
        let proximity = try #require(estimator.proximity(at: last))
        let factor = ProximityConfig.standard.uncertaintyFactor
        #expect(proximity.lowerMeters < proximity.estimatedMeters)
        #expect(proximity.estimatedMeters < proximity.upperMeters)
        #expect(abs(proximity.upperMeters / proximity.estimatedMeters - factor) < 1e-9)
        #expect(abs(proximity.estimatedMeters / proximity.lowerMeters - factor) < 1e-9)
        // About a factor of two either way: the honest error of a Bluetooth distance.
        #expect(factor > 1.5 && factor < 2.5)
    }

    @Test func noDistanceIsBeyondTheRangeOfBluetooth() throws {
        var estimator = ProximityEstimator()
        let last = feed(&estimator, -120, from: t0)
        let proximity = try #require(estimator.proximity(at: last))
        #expect(proximity.band == .inRange)
        #expect(proximity.estimatedMeters <= 100)
        #expect(proximity.upperMeters <= 100)
        #expect(proximity.lowerMeters <= 100)
    }

    @Test func oneWildReadingDoesNotMoveTheMedian() throws {
        var estimator = ProximityEstimator()
        for (index, rssi) in [-55, -55, -90, -55, -55].enumerated() {
            estimator.add(rssi: rssi, at: t0.addingTimeInterval(Double(index)))
        }
        let proximity = try #require(estimator.proximity(at: t0.addingTimeInterval(4)))
        #expect(proximity.band == .touching)
        #expect(abs(proximity.estimatedMeters - ProximityConfig.standard.distance(forRSSI: -55)) < 0.01)
    }

    @Test func aMovingSignalIsSmoothedNotJumped() throws {
        var estimator = ProximityEstimator()
        let last = feed(&estimator, -60, count: 10, from: t0)
        // The friend walks away: the next readings are weak, but the estimate follows in steps.
        estimator.add(rssi: -80, at: last.addingTimeInterval(0.5))
        estimator.add(rssi: -80, at: last.addingTimeInterval(1))
        let early = try #require(estimator.proximity(at: last.addingTimeInterval(1)))
        // Median of the last five is still -60 after two weak readings.
        #expect(abs(early.estimatedMeters - ProximityConfig.standard.distance(forRSSI: -60)) < 0.01)
        estimator.add(rssi: -80, at: last.addingTimeInterval(1.5))
        let later = try #require(estimator.proximity(at: last.addingTimeInterval(1.5)))
        #expect(later.estimatedMeters > early.estimatedMeters)
        #expect(later.estimatedMeters < ProximityConfig.standard.distance(forRSSI: -80))
    }

    @Test func theEstimateIsGoneWhenTheNewestReadingIsOlderThanTenSeconds() throws {
        var estimator = ProximityEstimator()
        let last = feed(&estimator, -65, from: t0)
        #expect(estimator.proximity(at: last.addingTimeInterval(10)) != nil)
        #expect(estimator.proximity(at: last.addingTimeInterval(10.5)) == nil)
    }

    @Test func aGapOfMoreThanTenSecondsStartsTheSmoothingOver() throws {
        var estimator = ProximityEstimator()
        let last = feed(&estimator, -55, from: t0)
        let later = last.addingTimeInterval(20)
        estimator.add(rssi: -80, at: later)
        let proximity = try #require(estimator.proximity(at: later))
        #expect(abs(proximity.estimatedMeters - ProximityConfig.standard.distance(forRSSI: -80)) < 0.01)
        #expect(proximity.band == .close || proximity.band == .near)
    }

    @Test func theBandDoesNotFlickerAtALimit() throws {
        let config = ProximityConfig.standard
        var estimator = ProximityEstimator()
        // Settle in "very close" (1 to 3 m), then hover around the 3 m limit.
        var at = feed(&estimator, -66, from: t0)
        let limit = config.rssi(atDistance: config.veryCloseLimit) // -69.5 dBm
        var bands: [ProximityBand] = []
        for step in 0..<40 {
            // 1 dB either side of the limit, alternating.
            let rssi = Int((limit + (step % 2 == 0 ? 1 : -1)).rounded())
            at = at.addingTimeInterval(0.5)
            estimator.add(rssi: rssi, at: at)
            bands.append(try #require(estimator.proximity(at: at)).band)
        }
        #expect(Set(bands).count == 1)
        // Clearly past the limit and the hysteresis: it changes, once.
        for _ in 0..<20 {
            at = at.addingTimeInterval(0.5)
            estimator.add(rssi: Int(limit) - 6, at: at)
        }
        #expect(try #require(estimator.proximity(at: at)).band == .close)
        // And comes back only when clearly past the limit the other way.
        for _ in 0..<20 {
            at = at.addingTimeInterval(0.5)
            estimator.add(rssi: Int(limit) + 6, at: at)
        }
        #expect(try #require(estimator.proximity(at: at)).band == .veryClose)
    }

    @Test func readingsThatAreNotSignalStrengthsAreIgnored() {
        var estimator = ProximityEstimator()
        estimator.add(rssi: 127, at: t0)
        estimator.add(rssi: 0, at: t0)
        estimator.add(rssi: -200, at: t0)
        #expect(estimator.lastReadingAt == nil)
        #expect(estimator.proximity(at: t0) == nil)
    }

    @Test func aClockThatWentBackStartsOver() throws {
        var estimator = ProximityEstimator()
        let last = feed(&estimator, -55, from: t0)
        let earlier = last.addingTimeInterval(-300)
        estimator.add(rssi: -80, at: earlier)
        let proximity = try #require(estimator.proximity(at: earlier))
        #expect(abs(proximity.estimatedMeters - ProximityConfig.standard.distance(forRSSI: -80)) < 0.01)
    }

    @Test func roundingPublishesHalfMetersBelowTenAndWholeMetersAbove() {
        func proximity(_ meters: Double) -> FriendProximity {
            FriendProximity(band: .close, estimatedMeters: meters, lowerMeters: 0, upperMeters: 0, updatedAt: Date())
        }
        #expect(proximity(2.74).roundedEstimateMeters == 2.5)
        #expect(proximity(2.76).roundedEstimateMeters == 3)
        #expect(proximity(12.4).roundedEstimateMeters == 12)
    }

    @Test func theBandOfADistanceFollowsTheLimits() {
        let config = ProximityConfig.standard
        #expect(config.band(forDistance: 0.4) == .touching)
        #expect(config.band(forDistance: 1) == .touching)
        #expect(config.band(forDistance: 1.01) == .veryClose)
        #expect(config.band(forDistance: 3) == .veryClose)
        #expect(config.band(forDistance: 8) == .close)
        #expect(config.band(forDistance: 20) == .near)
        #expect(config.band(forDistance: 20.1) == .inRange)
        #expect(ProximityBand.touching < ProximityBand.inRange)
    }
}

@Suite struct FriendProximityGPSTests {
    private func proximity(_ band: ProximityBand) -> FriendProximity {
        FriendProximity(band: band, estimatedMeters: 1, lowerMeters: 0.5, upperMeters: 2, updatedAt: Date())
    }

    @Test func theRangesMatchTheStandardLimits() {
        let config = ProximityConfig.standard
        #expect(ProximityBand.touching.rangeMeters == 0 ... config.touchingLimit)
        #expect(ProximityBand.veryClose.rangeMeters == config.touchingLimit ... config.veryCloseLimit)
        #expect(ProximityBand.close.rangeMeters == config.veryCloseLimit ... config.closeLimit)
        #expect(ProximityBand.near.rangeMeters == config.closeLimit ... config.nearLimit)
        #expect(ProximityBand.inRange.rangeMeters.lowerBound == config.nearLimit)
        #expect(ProximityBand.inRange.rangeMeters.upperBound == .infinity)
    }

    @Test func aGPSDistanceConsistentWithTheBandIsKeptHoweverWideItsUncertainty() {
        // "touching" with GPS saying 8 m and 10 m of uncertainty: nothing contradicts the band.
        #expect(proximity(.touching).gpsDistanceIsUseful(8, uncertaintyMeters: 10))
        #expect(proximity(.veryClose).gpsDistanceIsUseful(2, uncertaintyMeters: 5))
        #expect(proximity(.touching).gpsDistanceIsUseful(0.4, uncertaintyMeters: 0.5))
    }

    @Test func aGPSDistanceOutsideTheBandIsNotUseful() {
        #expect(!proximity(.close).gpsDistanceIsUseful(40, uncertaintyMeters: 4))
        #expect(!proximity(.inRange).gpsDistanceIsUseful(3, uncertaintyMeters: 4))
        #expect(!proximity(.near).gpsDistanceIsUseful(2, uncertaintyMeters: 4))
    }

    @Test func aGPSDistanceThatFitsTheBandIsKept() {
        #expect(proximity(.close).gpsDistanceIsUseful(5, uncertaintyMeters: 3))
        #expect(proximity(.close).gpsDistanceIsUseful(9, uncertaintyMeters: 3)) // just past the limit, within the uncertainty
        #expect(proximity(.near).gpsDistanceIsUseful(14, uncertaintyMeters: 8))
        #expect(proximity(.inRange).gpsDistanceIsUseful(60, uncertaintyMeters: 30))
        #expect(proximity(.inRange).gpsDistanceIsUseful(18, uncertaintyMeters: 6)) // within the uncertainty of the edge
    }
}
