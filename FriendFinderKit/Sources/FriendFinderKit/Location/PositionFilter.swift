import Foundation

/// One position per person, as steady as Find My: a constant-velocity Kalman filter with stationary
/// detection, for a stream of GPS fixes that jump about.
///
/// Create one per person and feed it every fix of that person as it arrives. Pure: no clock inside (the
/// times come in with the fix), no logging, nothing stored but the filter state. It is a value: keep it in
/// a dictionary, copy it, send it between tasks.
///
/// - Model. State per axis: position and velocity, in metres east and north of the first fix of the
///   current track (a local tangent plane, good for kilometres). Acceleration is white noise, small
///   while the fixes match a steady walk and larger while they do not (a turn, a start, a stop): the
///   average squared innovation chooses.
/// - Measurement noise comes from the fix's `horizontalAccuracy`, read as one standard deviation per axis.
/// - Gating. A fix far from what the filter expects is not believed alone: it waits for the next fix to
///   agree with it. A jump is followed at the second fix; a lone bad fix is dropped.
/// - Stationary detection. When the last ten fixes show no trend and no more scatter than their accuracy
///   allows, the person stands still: the output is held exactly where it is and the velocity is no
///   longer integrated. Two fixes in a row whose mean is far from the held position end the hold, and
///   the filter restarts moving, from where those two fixes agree.
public struct PositionFilter: Sendable {
    /// What one fix did to the filtered position.
    public struct Output: Sendable, Equatable {
        /// The position to show.
        public let coordinate: Coordinate
        /// True when this output is a fresh start and not a continuation of the previous one: the first
        /// fix, a fix more than `resetGap` after the last one, or a confirmed jump of more than 20 m.
        /// Crossfade to it; do not glide.
        public let didReset: Bool
        /// True while the person is judged to stand still. The coordinate does not move meanwhile.
        public let isStationary: Bool

        public init(coordinate: Coordinate, didReset: Bool, isStationary: Bool) {
            self.coordinate = coordinate
            self.didReset = didReset
            self.isStationary = isStationary
        }
    }

    /// A gap longer than this (seconds between two fixes) starts the filter over.
    public static let resetGap: TimeInterval = 30

    public init() {
        self.init(tuning: Tuning())
    }

    /// Feeds one fix and returns the position to show.
    ///
    /// - Parameters:
    ///   - coordinate: the fix, WGS 84.
    ///   - horizontalAccuracy: metres, the 68 % radius Core Location reports; `nil`, zero or negative
    ///     means unknown and is taken as 20 m.
    ///   - fixTime: when the fix was taken (`FriendState.updatedAt`, not the arrival time). Orders the
    ///     fixes and gives the time step. A fix not newer than the last one seen (it came late over
    ///     another path, or twice) changes nothing: the previous output comes back, `didReset` false.
    ///   - receivedAt: when it reached this phone. A fix cannot be from the future, so a `fixTime` later
    ///     than this (a clock running ahead) is replaced by it.
    public mutating func update(
        coordinate: Coordinate,
        horizontalAccuracy: Double?,
        fixTime: Date,
        receivedAt: Date
    ) -> Output {
        let time = min(fixTime, receivedAt).timeIntervalSinceReferenceDate
        guard coordinate.latitude.isFinite, coordinate.longitude.isFinite, time.isFinite else {
            return track?.output(didReset: false)
                ?? Output(coordinate: coordinate, didReset: true, isStationary: false)
        }
        let variance = tuning.variance(forAccuracy: horizontalAccuracy)
        guard var current = track, time - current.seenTime <= Self.resetGap else {
            let fresh = Track(origin: coordinate, time: time, variance: variance, tuning: tuning)
            track = fresh
            return fresh.output(didReset: true)
        }
        if time <= current.seenTime {
            return current.output(didReset: false)
        }
        let (east, north) = current.plane.toMeters(coordinate)
        let output = current.accept(Fix(east: east, north: north, time: time, variance: variance))
        track = current
        return output
    }

    // MARK: - Tuning

    struct Tuning: Sendable {
        /// Acceleration noise, (m/s²)² per second: the small one while the fixes keep matching a steady
        /// walk, the large one while they do not (a turn, a start, a stop), and the average squared
        /// normalised innovation (2 expected) that moves between them.
        var processNoise = 0.0003
        var maneuverNoise = 0.03
        var innovationAverageLow = 3.0
        var innovationAverageHigh = 8.0
        var innovationWeight = 0.35
        /// Velocity uncertainty of a fresh track, (m/s)².
        var startVelocityVariance = 1.5
        /// Squared normalised distance (2 degrees of freedom) beyond which a moving fix is not believed
        /// alone: 4 sigma.
        var movingGate = 16.0
        /// The same against a held position, where a miss only makes the fix a suspect, and the mean
        /// of two suspects in a row must then pass `holdPairGate` (both squared, 2 degrees of freedom).
        /// Measured: no still person of 1000 simulated ones was let go by mistake in 40 fixes.
        var holdGate = 4.6
        var holdPairGate = 22.0
        /// Fixes in the stationary test window.
        var windowSize = 10
        /// What the window may show: squared trend (2 degrees of freedom, 95 %) and squared scatter
        /// (2 x (windowSize - 2) degrees of freedom, 99 % for the default size).
        var trendGate = 6.0
        var scatterGate = 32.0
        /// A restart farther than this from what was shown is a `didReset`.
        var jumpMeters = 20.0
        /// Two fixes that miss the track agree with each other when they are this many combined sigmas
        /// plus `walkSpeed` apart at most.
        var agreeSigmas = 3.5
        var walkSpeed = 3.0
        /// One axis' standard deviation as a fraction of the reported accuracy. 1: the radius is read as
        /// one standard deviation per axis, which is 1.5 times what a 68 % circle means, on purpose:
        /// phones report their accuracy on the hopeful side.
        var sigmaPerAccuracy = 1.0
        var unknownAccuracy = 20.0
        var holdWeightCap = 30.0

        func variance(forAccuracy accuracy: Double?) -> Double {
            let radius = accuracy.flatMap { $0.isFinite && $0 > 0 ? $0 : nil } ?? unknownAccuracy
            let sigma = min(150, max(3, radius)) * sigmaPerAccuracy
            return sigma * sigma
        }
    }

    init(tuning: Tuning) {
        self.tuning = tuning
    }

    private let tuning: Tuning
    private var track: Track?

    // MARK: - State

    private struct Fix {
        var east: Double
        var north: Double
        var time: Double
        var variance: Double
    }

    /// Local tangent plane around the first fix of a track.
    private struct Plane {
        static let metersPerDegreeLatitude = 6_371_008.8 * .pi / 180

        let origin: Coordinate
        let metersPerDegreeLongitude: Double

        init(origin: Coordinate) {
            self.origin = origin
            metersPerDegreeLongitude = Self.metersPerDegreeLatitude * max(0.01, cos(origin.latitude * .pi / 180))
        }

        func toMeters(_ coordinate: Coordinate) -> (east: Double, north: Double) {
            ((coordinate.longitude - origin.longitude) * metersPerDegreeLongitude,
             (coordinate.latitude - origin.latitude) * Self.metersPerDegreeLatitude)
        }

        func coordinate(east: Double, north: Double) -> Coordinate {
            Coordinate(latitude: origin.latitude + north / Self.metersPerDegreeLatitude,
                       longitude: origin.longitude + east / metersPerDegreeLongitude)
        }
    }

    private struct Hold {
        var east: Double
        var north: Double
        var weight: Double
    }

    private struct Track {
        let tuning: Tuning
        let plane: Plane
        /// Time of the newest fix seen, accepted or not: orders the fixes and measures the gap.
        var seenTime: Double
        /// Time of the Kalman state.
        var filterTime: Double
        var east = 0.0
        var north = 0.0
        var velocityEast = 0.0
        var velocityNorth = 0.0
        var positionVariance: Double
        var crossVariance = 0.0
        var velocityVariance: Double
        /// Running average of the squared normalised innovation; 2 when the filter's model fits.
        var innovationAverage = 2.0
        var shownEast = 0.0
        var shownNorth = 0.0
        /// The newest accepted fixes, for the stationary test.
        var window: [Fix]
        var hold: Hold?
        /// Fixes that did not fit, waiting for the next one to agree.
        var suspects: [Fix] = []
        var disagreements = 0

        init(origin: Coordinate, time: Double, variance: Double, tuning: Tuning) {
            self.tuning = tuning
            plane = Plane(origin: origin)
            seenTime = time
            filterTime = time
            positionVariance = variance
            velocityVariance = tuning.startVelocityVariance
            window = [Fix(east: 0, north: 0, time: time, variance: variance)]
        }

        func output(didReset: Bool) -> Output {
            Output(coordinate: plane.coordinate(east: shownEast, north: shownNorth),
                   didReset: didReset, isStationary: hold != nil)
        }

        mutating func accept(_ fix: Fix) -> Output {
            seenTime = fix.time
            // While moving, a fix that agrees with a waiting suspect settles it, even if it only just fits
            // the old track: a miss that far out is not noise.
            if hold == nil, let waiting = suspects.last, agree(waiting, fix) {
                return restart(from: [waiting, fix])
            }
            if fits(fix) {
                suspects.removeAll()
                disagreements = 0
                apply(fix)
                return output(didReset: false)
            }
            suspects.append(fix)
            guard suspects.count >= 2 else { return output(didReset: false) }
            let older = suspects[suspects.count - 2]
            let newer = suspects[suspects.count - 1]
            if agree(older, newer) {
                if let hold {
                    // Held: two misses in a row end it only when their mean is far from the held
                    // position, far beyond what the noise of two fixes makes of a still person.
                    let meanEast = (older.east + newer.east) / 2 - hold.east
                    let meanNorth = (older.north + newer.north) / 2 - hold.north
                    let variance = (older.variance + newer.variance) / 4 + 1 / hold.weight
                    guard (meanEast * meanEast + meanNorth * meanNorth) / variance > tuning.holdPairGate else {
                        suspects = [newer]
                        return output(didReset: false)
                    }
                }
                return restart(from: [older, newer])
            }
            // Neither the track nor each other: wait on the newer one. After a second such pair the
            // newest fix is the position, whatever it disagrees with.
            suspects = [newer]
            disagreements += 1
            return disagreements >= 2 ? restart(from: [newer]) : output(didReset: false)
        }

        /// Two fixes agree when they are no farther apart than their combined noise and a walk allow.
        func agree(_ older: Fix, _ newer: Fix) -> Bool {
            let apart = hypot(newer.east - older.east, newer.north - older.north)
            return apart <= tuning.agreeSigmas * (older.variance + newer.variance).squareRoot()
                + tuning.walkSpeed * (newer.time - older.time)
        }

        /// Does the fix agree with what the track expects: the held position, or the filter's prediction?
        func fits(_ fix: Fix) -> Bool {
            if let hold {
                let distanceSquared = square(fix.east - hold.east) + square(fix.north - hold.north)
                return distanceSquared / (fix.variance + 1 / hold.weight) < tuning.holdGate
            }
            let ahead = max(0, fix.time - filterTime)
            let predictedEast = east + velocityEast * ahead
            let predictedNorth = north + velocityNorth * ahead
            let predictedVariance = positionVariance + 2 * ahead * crossVariance
                + ahead * ahead * velocityVariance + tuning.processNoise * ahead * ahead * ahead / 3
            let distanceSquared = square(fix.east - predictedEast) + square(fix.north - predictedNorth)
            return distanceSquared / (fix.variance + predictedVariance) < tuning.movingGate
        }

        mutating func apply(_ fix: Fix) {
            window.append(fix)
            if window.count > tuning.windowSize { window.removeFirst(window.count - tuning.windowSize) }
            if var held = hold {
                // Standing still: refine the mean the next fixes are tested against, show nothing new.
                let weight = 1 / fix.variance
                let total = min(held.weight + weight, tuning.holdWeightCap * weight)
                held.east += (fix.east - held.east) * weight / total
                held.north += (fix.north - held.north) * weight / total
                held.weight = total
                hold = held
                return
            }
            kalmanUpdate(fix)
            shownEast = east
            shownNorth = north
            if looksStationary() {
                hold = windowMean()
            }
        }

        mutating func kalmanUpdate(_ fix: Fix) {
            let dt = max(0, fix.time - filterTime)
            let level = min(1, max(0, (innovationAverage - tuning.innovationAverageLow)
                / (tuning.innovationAverageHigh - tuning.innovationAverageLow)))
            let q = tuning.processNoise * pow(tuning.maneuverNoise / tuning.processNoise, level)
            east += velocityEast * dt
            north += velocityNorth * dt
            let predictedPosition = positionVariance + 2 * dt * crossVariance
                + dt * dt * velocityVariance + q * dt * dt * dt / 3
            let predictedCross = crossVariance + dt * velocityVariance + q * dt * dt / 2
            let predictedVelocity = velocityVariance + q * dt
            let innovationVariance = predictedPosition + fix.variance
            let positionGain = predictedPosition / innovationVariance
            let velocityGain = predictedCross / innovationVariance
            let innovationEast = fix.east - east
            let innovationNorth = fix.north - north
            let squared = (innovationEast * innovationEast + innovationNorth * innovationNorth) / innovationVariance
            innovationAverage += tuning.innovationWeight * (min(squared, 30) - innovationAverage)
            east += positionGain * innovationEast
            north += positionGain * innovationNorth
            velocityEast += velocityGain * innovationEast
            velocityNorth += velocityGain * innovationNorth
            positionVariance = (1 - positionGain) * predictedPosition
            crossVariance = (1 - positionGain) * predictedCross
            velocityVariance = max(0, predictedVelocity - velocityGain * predictedCross)
            filterTime = fix.time
        }

        /// Starts a new moving track at the weighted mean of the fixes, with the velocity unknown.
        mutating func restart(from fixes: [Fix]) -> Output {
            let weights = fixes.map { 1 / $0.variance }
            let total = weights.reduce(0, +)
            let meanEast = zip(fixes, weights).reduce(0) { $0 + $1.0.east * $1.1 } / total
            let meanNorth = zip(fixes, weights).reduce(0) { $0 + $1.0.north * $1.1 } / total
            let far = hypot(meanEast - shownEast, meanNorth - shownNorth) > tuning.jumpMeters
            east = meanEast
            north = meanNorth
            velocityEast = 0
            velocityNorth = 0
            positionVariance = 1 / total
            crossVariance = 0
            velocityVariance = tuning.startVelocityVariance
            innovationAverage = 2
            filterTime = fixes[fixes.count - 1].time
            shownEast = meanEast
            shownNorth = meanNorth
            window = fixes
            hold = nil
            suspects.removeAll()
            disagreements = 0
            return output(didReset: far)
        }

        // MARK: Stationary test

        func windowMean() -> Hold {
            let weights = window.map { 1 / $0.variance }
            let total = weights.reduce(0, +)
            return Hold(east: zip(window, weights).reduce(0) { $0 + $1.0.east * $1.1 } / total,
                        north: zip(window, weights).reduce(0) { $0 + $1.0.north * $1.1 } / total,
                        weight: total)
        }

        /// A weighted straight-line fit through the window, per axis. Standing still means the slope
        /// (the velocity) is zero within its uncertainty and the points scatter no more than their
        /// accuracy says.
        func looksStationary() -> Bool {
            guard window.count >= tuning.windowSize else { return false }
            let start = window[0].time
            var sumW = 0.0, sumT = 0.0, sumTT = 0.0
            var sumEast = 0.0, sumNorth = 0.0, sumTEast = 0.0, sumTNorth = 0.0
            for fix in window {
                let w = 1 / fix.variance
                let t = fix.time - start
                sumW += w
                sumT += w * t
                sumTT += w * t * t
                sumEast += w * fix.east
                sumNorth += w * fix.north
                sumTEast += w * t * fix.east
                sumTNorth += w * t * fix.north
            }
            let determinant = sumW * sumTT - sumT * sumT
            guard determinant > 1e-12 else { return false }
            let slopeEast = (sumW * sumTEast - sumT * sumEast) / determinant
            let slopeNorth = (sumW * sumTNorth - sumT * sumNorth) / determinant
            let interceptEast = (sumEast - slopeEast * sumT) / sumW
            let interceptNorth = (sumNorth - slopeNorth * sumT) / sumW
            let slopeVariance = sumW / determinant
            let trend = (slopeEast * slopeEast + slopeNorth * slopeNorth) / slopeVariance
            var scatter = 0.0
            for fix in window {
                let t = fix.time - start
                scatter += (square(fix.east - interceptEast - slopeEast * t)
                    + square(fix.north - interceptNorth - slopeNorth * t)) / fix.variance
            }
            return trend < tuning.trendGate && scatter < tuning.scatterGate
        }
    }
}

private func square(_ value: Double) -> Double { value * value }
