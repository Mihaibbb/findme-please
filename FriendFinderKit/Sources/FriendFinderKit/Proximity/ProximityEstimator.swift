import Foundation

/// Turns the signal strength readings of one link into a distance band and an estimate.
/// Pure: the caller passes the time of every reading. One estimator per link; the engine
/// reads the one of the link that carries a friend's direct frames.
///
/// Pipeline: the median of the newest `medianWindow` readings (none older than `maxReadingAge`
/// against the newest), then exponential smoothing of that median, then the log-distance model
/// (`ProximityConfig`), then the band with hysteresis. Bluetooth gives a distance only
/// roughly and never a direction.
struct ProximityEstimator: Sendable, Equatable {
    private struct Reading: Sendable, Equatable {
        var rssi: Int
        var at: Date
    }

    private let config: ProximityConfig
    private var readings: [Reading] = []
    private var smoothed: Double?
    private var band: ProximityBand?

    init(config: ProximityConfig = .standard) {
        self.config = config
    }

    /// When the newest reading was taken; nil before the first one.
    var lastReadingAt: Date? { readings.last?.at }

    /// Adds a reading taken at `at`. A reading outside `ProximityConfig.validRSSI` is ignored.
    /// A reading older than the newest one (the clock went back) starts everything over.
    mutating func add(rssi: Int, at: Date) {
        guard config.validRSSI.contains(rssi) else { return }
        if let last = readings.last, at < last.at {
            reset()
        }
        readings.removeAll { at.timeIntervalSince($0.at) > config.maxReadingAge }
        if readings.isEmpty {
            smoothed = nil
            band = nil
        }
        readings.append(Reading(rssi: rssi, at: at))
        if readings.count > config.medianWindow {
            readings.removeFirst(readings.count - config.medianWindow)
        }

        let median = Self.median(readings.map { Double($0.rssi) })
        let next = smoothed.map { config.smoothingFactor * median + (1 - config.smoothingFactor) * $0 } ?? median
        smoothed = next
        band = nextBand(for: next)
    }

    /// Forgets every reading.
    mutating func reset() {
        readings.removeAll()
        smoothed = nil
        band = nil
    }

    /// The estimate at `now`; nil when there is no reading or the newest is older than
    /// `maxReadingAge` (or in the future by more than that: the clock went back).
    func proximity(at now: Date) -> FriendProximity? {
        guard let last = readings.last, let smoothed, let band else { return nil }
        let age = now.timeIntervalSince(last.at)
        guard age <= config.maxReadingAge, age >= -config.maxReadingAge else { return nil }
        let estimate = config.distance(forRSSI: smoothed)
        let factor = config.uncertaintyFactor
        return FriendProximity(
            band: band,
            estimatedMeters: min(estimate, config.rangeCeiling),
            lowerMeters: min(estimate / factor, config.rangeCeiling),
            upperMeters: min(estimate * factor, config.rangeCeiling),
            updatedAt: last.at
        )
    }

    // MARK: - Band with hysteresis

    private func nextBand(for smoothed: Double) -> ProximityBand {
        guard var current = band else {
            return config.band(forDistance: config.distance(forRSSI: smoothed))
        }
        // The strength that marks the limit between band `index` and band `index + 1`.
        func edge(_ index: Int) -> Double { config.rssi(atDistance: config.limits[index]) }
        // Closer: past the edge by the hysteresis, one band at a time.
        while current.rawValue > 0, smoothed >= edge(current.rawValue - 1) + config.hysteresisDB {
            current = ProximityBand(rawValue: current.rawValue - 1)!
        }
        // Farther: the same, the other way.
        while current != .inRange, smoothed < edge(current.rawValue) - config.hysteresisDB {
            current = ProximityBand(rawValue: current.rawValue + 1)!
        }
        return current
    }

    private static func median(_ values: [Double]) -> Double {
        let sorted = values.sorted()
        let middle = sorted.count / 2
        return sorted.count % 2 == 1 ? sorted[middle] : (sorted[middle - 1] + sorted[middle]) / 2
    }
}
