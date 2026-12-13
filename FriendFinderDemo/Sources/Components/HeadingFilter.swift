import Foundation

/// The one filter behind everything that turns with the phone: the dial and arrows, the cone on my
/// dot, the words for a direction and the heading-up map. Pure (Foundation only, no clock of its
/// own), so `scripts/test-heading.sh` runs it on angle series.
///
/// Feed it what the engine publishes (degrees clockwise from north, the compass's accuracy, the
/// time); read `display`, a CONTINUOUS angle: it never wraps at 0/360, so a view that rotates by it
/// turns the short way round whatever the heading is (359 to 1 is +2, not -358).
///
/// What it does, in order:
/// 1. Bad readings (accuracy negative or worse than `Config.maxAccuracy`, or the phone face down)
///    are ignored: `state` becomes `.frozen` and `display` stays on the last good direction. A run
///    of bad readings longer than `Config.frozenGrace` (the engine's own 5 s) ends in `.none`, and
///    so does a `nil` reading (the engine gave up): the views then say the compass is unavailable.
///    Nothing ever snaps to north.
/// 2. A low-pass on the direction (an exponential one, `Config.timeConstant`, which is the same as
///    a low-pass on the unit vector for the small steps between readings, and averages 359 and 1
///    to 0). The time constant shrinks with the size of the error (`Config.fastTurn`), so a quick
///    half turn is followed in well under half a second, while the ±2° of a steady compass is
///    smoothed with the full constant. A plain vector low-pass would stall at exactly 180°, where
///    the vector passes through zero.
/// 3. A dead band that only holds a RESTING heading: `display` stays put until the smoothed
///    direction is `Config.deadBand` away from it. It then follows from where it is (no jump),
///    gives back the lag at `Config.catchUpRate`, and from then on follows the smoothed direction
///    continuously, with no dead band, for as long as the turn lasts. The turn is over (and the dead
///    band holds again) only when the smoothed direction has stayed within `Config.quietRange`
///    for `Config.quietTime`: a slow steady turn of 1.5 deg/s or more never stalls once it started.
struct HeadingFilter {
    struct Config {
        /// Nothing moves below this many degrees of change.
        var deadBand = 4.0
        /// Low-pass time constant for small errors, seconds.
        var timeConstant = 0.25
        /// The time constant is divided by `1 + error / fastTurn` (degrees), so big turns are quick.
        var fastTurn = 30.0
        /// A reading with a worse accuracy than this (degrees) is ignored ...
        var maxAccuracy = 30.0
        /// ... until it is better than this (so one reading at the edge does not flap).
        var recoveredAccuracy = 25.0
        /// Seconds of bad readings after which there is no heading (the engine's own grace).
        var frozenGrace = 5.0
        /// Degrees per second at which the dead band's lag is given back while turning.
        var catchUpRate = 6.0
        /// A turn is over when the smoothed direction has moved less than this many degrees ...
        var quietRange = 1.2
        /// ... over this many seconds (hysteresis on leaving the moving state).
        var quietTime = 1.0
        /// A phone lying face up and flat still gives a good direction (the top edge), and it is
        /// how most people hold it to follow an arrow, so by default only face down is ignored.
        /// True ignores flat too.
        var ignoresFlat = false
    }

    enum State: Equatable {
        /// No heading: nothing was read yet, the engine gave none, or bad readings lasted too long.
        case none
        case good
        /// Bad readings or a face-down phone: `display` stays on the last good direction.
        case frozen
    }

    /// How the phone lies, from gravity (`posture(gravityX:y:z:)`).
    enum Posture: Equatable {
        case normal
        /// Screen up, lying flat.
        case flat
        /// Screen down.
        case faceDown
    }

    let config: Config
    private(set) var state = State.none
    /// The continuous angle to rotate by, in degrees; `nil` when `state` is `.none`.
    private(set) var display: Double?

    /// The smoothed direction, continuous.
    private var smooth = 0.0
    /// Where the smoothing is going: the last good reading, continuous.
    private var target = 0.0
    private var holding = false
    private var moving = false
    /// How far `display` is behind `smooth` while `moving`.
    private var lag = 0.0
    /// The window in which a turn is judged over: when it began and the smoothed range in it.
    private var quietStart = 0.0
    private var quietLow = 0.0
    private var quietHigh = 0.0
    private var lastTime: TimeInterval?
    private var badReading = false
    private var badSince: TimeInterval?
    private var posture = Posture.normal

    init(config: Config = Config()) {
        self.config = config
    }

    /// `display` wrapped into 0..<360, for words and for the Live Activity.
    var degrees: Double? { display.map(Self.wrap) }

    /// True while `advance(to:)` still has something to do: the smoothing has not arrived, or a
    /// freeze may run out. A clock may stop ticking when this is false.
    var needsAdvance: Bool {
        guard display != nil else { return false }
        return abs(target - smooth) > 0.02 || badReading || moving
    }

    /// A reading. `degrees` nil means the engine has no heading (the compass is unavailable);
    /// `accuracy` nil means the compass gave none (accepted).
    mutating func feed(degrees: Double?, accuracy: Double?, at time: TimeInterval) {
        advance(to: time)
        guard let degrees, degrees.isFinite else {
            clear()
            return
        }
        let usable: Bool
        if let accuracy {
            usable = accuracy.isFinite && accuracy >= 0 && accuracy <= (badReading ? config.recoveredAccuracy : config.maxAccuracy)
        } else {
            usable = true
        }
        guard usable, !ignoresPosture else {
            if !usable, holding, !badReading {
                badReading = true
                badSince = time
            }
            updateState()
            return
        }
        badReading = false
        badSince = nil
        let raw = Self.wrap(degrees)
        if !holding {
            holding = true
            smooth = raw
            target = raw
            display = raw
            moving = false
        } else {
            target += Self.delta(from: target, to: raw)
        }
        updateState()
        applyDeadBand(at: time)
    }

    /// How the phone lies now, which can change with no new reading.
    mutating func setPosture(_ new: Posture, at time: TimeInterval) {
        advance(to: time)
        posture = new
        updateState()
    }

    /// Moves the smoothing to `time`. Call it on a clock while `needsAdvance`.
    mutating func advance(to time: TimeInterval) {
        defer { lastTime = time }
        guard let last = lastTime, holding, time > last else { return }
        if let badSince, time - badSince >= config.frozenGrace {
            clear()
            return
        }
        var remaining = time - last
        // Small steps, because the time constant depends on the error.
        while remaining > 0 {
            let step = min(remaining, 0.02)
            remaining -= step
            let error = target - smooth
            if abs(error) < 0.02 {
                smooth = target
                break
            }
            let tau = config.timeConstant / (1 + abs(error) / config.fastTurn)
            smooth += error * (1 - exp(-step / tau))
        }
        applyDeadBand(at: time, elapsed: time - last)
    }

    private var ignoresPosture: Bool {
        posture == .faceDown || (config.ignoresFlat && posture == .flat)
    }

    private mutating func clear() {
        state = .none
        display = nil
        holding = false
        moving = false
        badReading = false
        badSince = nil
    }

    private mutating func updateState() {
        guard holding else {
            state = .none
            return
        }
        state = (badReading || ignoresPosture) ? .frozen : .good
    }

    /// `display` follows `smooth` once it is a dead band away, and while a turn lasts.
    private mutating func applyDeadBand(at time: TimeInterval, elapsed: TimeInterval = 0) {
        guard holding, let shown = display, state != .frozen else { return }
        if !moving {
            guard abs(smooth - shown) >= config.deadBand else { return }
            moving = true
            // A fast turn carries `display` along: the lag it keeps is at most the dead band.
            lag = max(-config.deadBand, min(config.deadBand, smooth - shown))
            quietStart = time
            quietLow = smooth
            quietHigh = smooth
        }
        // `display` is `smooth` less the lag; the lag is given back slowly while the turn lasts, so
        // `display` never jumps.
        let give = config.catchUpRate * elapsed
        lag = lag.magnitude <= give ? 0 : lag - (lag < 0 ? -give : give)
        display = smooth - lag
        // The turn is over when the lag is given back and the smoothed direction has been quiet for
        // `quietTime` (judged in consecutive windows, so a slow steady turn is never "over").
        quietLow = min(quietLow, smooth)
        quietHigh = max(quietHigh, smooth)
        if time - quietStart >= config.quietTime {
            if lag == 0, quietHigh - quietLow < config.quietRange {
                moving = false
            } else {
                quietStart = time
                quietLow = smooth
                quietHigh = smooth
            }
        }
    }

    // MARK: Angle maths

    /// Degrees wrapped into 0..<360.
    static func wrap(_ degrees: Double) -> Double {
        var wrapped = degrees.truncatingRemainder(dividingBy: 360)
        if wrapped < 0 { wrapped += 360 }
        return wrapped >= 360 ? 0 : wrapped
    }

    /// The signed shortest turn from `from` to `to`, in -180..<180.
    static func delta(from: Double, to: Double) -> Double {
        var difference = (to - from).truncatingRemainder(dividingBy: 360)
        if difference >= 180 { difference -= 360 }
        if difference < -180 { difference += 360 }
        return difference
    }

    /// `previous` moved by the shortest signed turn to the direction of `next`: what a rotating
    /// view is driven by, so it never goes the long way round.
    static func unwrapped(previous: Double, next: Double) -> Double {
        previous + delta(from: previous, to: next)
    }

    /// The posture from the accelerometer's gravity reading, in g, in the phone's own axes (z out
    /// of the screen: a phone lying face up reads z of -1, face down +1).
    static func posture(gravityX x: Double, y: Double, z: Double) -> Posture {
        let length = (x * x + y * y + z * z).squareRoot()
        guard length > 0.5 else { return .normal }
        let out = z / length
        if out > 0.8 { return .faceDown }
        if out < -0.8 { return .flat }
        return .normal
    }
}
