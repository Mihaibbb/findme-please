import Foundation

/// Every constant of the Bluetooth proximity estimate in one place (docs/DECISIONS.md, entry 65).
struct ProximityConfig: Sendable, Equatable {
    /// Signal strength a phone reports from 1 m away, in dBm. Phones differ by several dB
    /// (antenna, case, how it is held), a phone in a pocket or a bag loses another 5 to 10 dB
    /// and reads as farther than it is. This is the value Bluetooth beacons commonly use; it
    /// has not been measured on the phones of this project (docs/NEXT_STEPS.md has the plan).
    var referenceRSSI: Double = -59

    /// Path-loss exponent of the log-distance model: 2 in free space, 2.5 to 4 indoors. 2.2 is
    /// a compromise that favours short distances, where the answer matters most. Indoors the
    /// real exponent is usually higher, so far distances are underestimated.
    var pathLossExponent: Double = 2.2

    /// How many of the newest readings the median takes.
    var medianWindow = 5

    /// Weight of the newest median in the exponential smoothing that follows it.
    var smoothingFactor = 0.5

    /// Readings older than this (against the newest one) are dropped; a gap this long
    /// starts the smoothing over, and the estimate is gone once the newest reading is this old.
    var maxReadingAge: TimeInterval = 10

    /// Hysteresis between bands, in dB: a band changes only when the smoothed strength is this
    /// far past the limit.
    var hysteresisDB = 2.0

    /// One standard deviation of a single signal strength reading around the model, in dB
    /// (a typical figure indoors). The lower and upper bounds of an estimate are the estimate
    /// moved by this many dB either way: about two thirds of real distances fall in between,
    /// for a phone held in the hand. The loss of a body or a pocket (5 to 10 dB, see
    /// `referenceRSSI`) is not in the bounds: a phone carried that way reads as farther than
    /// the upper bound says.
    var uncertaintyDB = 6.0

    /// Estimated-distance limits of the bands, in meters: touching, very close, close, near.
    var touchingLimit = 1.0
    var veryCloseLimit = 3.0
    var closeLimit = 8.0
    var nearLimit = 20.0

    /// No upper bound is above this: the range of Bluetooth LE.
    var rangeCeiling = 100.0

    /// Readings outside this range are not signal strengths (127 means "not available").
    var validRSSI: ClosedRange<Int> = -127 ... -1

    static let standard = ProximityConfig()

    /// Limits of the bands that have one, closest first.
    var limits: [Double] { [touchingLimit, veryCloseLimit, closeLimit, nearLimit] }

    /// Distance in meters the model gives for `rssi` dBm.
    func distance(forRSSI rssi: Double) -> Double {
        pow(10, (referenceRSSI - rssi) / (10 * pathLossExponent))
    }

    /// Signal strength in dBm the model gives at `meters`.
    func rssi(atDistance meters: Double) -> Double {
        referenceRSSI - 10 * pathLossExponent * log10(meters)
    }

    /// The factor the uncertainty makes: lower = estimate / factor, upper = estimate * factor.
    var uncertaintyFactor: Double {
        pow(10, uncertaintyDB / (10 * pathLossExponent))
    }

    /// The band `meters` falls in, without hysteresis.
    func band(forDistance meters: Double) -> ProximityBand {
        for (index, limit) in limits.enumerated() where meters <= limit {
            return ProximityBand(rawValue: index)!
        }
        return .inRange
    }
}
