import Foundation

/// A small fixed-seed generator (SplitMix64), so every run draws the same noise.
struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

// Angle series for HeadingFilter. Readings come at 10 Hz (the engine's rate), the display is read
// at 20 Hz in between (the app's clock), as in the app.

var failures = 0
func check(_ name: String, _ ok: Bool, _ detail: String) {
    if !ok { failures += 1 }
    print("\(ok ? "PASS" : "FAIL")  \(name): \(detail)")
}
func f1(_ value: Double) -> String { String(format: "%.2f", value) }

struct Sample {
    let degrees: Double?
    let accuracy: Double?
    var posture = HeadingFilter.Posture.normal
}

/// Runs `series` (one sample per 0.1 s), ticking the filter every 0.05 s. Returns, per reading, the
/// continuous display and the state, and the largest change of the display between two readings.
struct Run {
    var outputs: [Double?] = []
    var states: [HeadingFilter.State] = []
    var maxStep = 0.0
    var maxInputStep = 0.0
    var maxTickStep = 0.0
    /// The display at every 20 Hz tick (the readings' own instants included).
    var ticks: [Double] = []
}

func run(_ series: [Sample], config: HeadingFilter.Config = .init(), tail: Double = 0) -> Run {
    var filter = HeadingFilter(config: config)
    var result = Run()
    var time = 100.0
    var previousOutput: Double?
    var previousInput: Double?
    var previousTick: Double?
    func note(_ value: Double?) {
        if let value, let previousTick { result.maxTickStep = max(result.maxTickStep, abs(value - previousTick)) }
        previousTick = value
        if let value { result.ticks.append(value) }
    }
    for sample in series {
        filter.setPosture(sample.posture, at: time)
        filter.feed(degrees: sample.degrees, accuracy: sample.accuracy, at: time)
        note(filter.display)
        result.outputs.append(filter.display)
        result.states.append(filter.state)
        if let now = filter.display, let previousOutput {
            result.maxStep = max(result.maxStep, abs(now - previousOutput))
        }
        if let input = sample.degrees, let previousInput {
            result.maxInputStep = max(result.maxInputStep, abs(HeadingFilter.delta(from: previousInput, to: input)))
        }
        previousOutput = filter.display
        previousInput = sample.degrees
        time += 0.05
        filter.advance(to: time)
        note(filter.display)
        time += 0.05
        filter.advance(to: time)
        note(filter.display)
    }
    // Let it settle for `tail` more seconds.
    var left = tail
    while left > 0 {
        time += 0.05
        left -= 0.05
        filter.advance(to: time)
        note(filter.display)
    }
    result.outputs.append(filter.display)
    result.states.append(filter.state)
    return result
}

func sweep(from start: Double, step: Double, count: Int, accuracy: Double? = 10) -> [Sample] {
    (0..<count).map { Sample(degrees: HeadingFilter.wrap(start + step * Double($0)), accuracy: accuracy) }
}

// 1. A sweep across 0 in both directions: continuous, never a jump by 360, and no step larger than
//    the input step (plus the dead band's slow give-back, 6 deg/s = 0.6 deg per reading).
do {
    let up = run(sweep(from: 340, step: 3, count: 24), tail: 2)   // 340 ... 409 = 49
    let down = run(sweep(from: 20, step: -3, count: 24), tail: 2) // 20 ... -49
    let upEnd = up.outputs.last!!, downEnd = down.outputs.last!!
    check("sweep up across 0", up.maxTickStep <= 3 + 0.35 && abs(upEnd - 409) < 4.5 && upEnd > 360,
          "max step between two ticks \(f1(up.maxTickStep)) deg (input step 3), ends at \(f1(upEnd)) (input 409)")
    check("sweep down across 0", down.maxTickStep <= 3 + 0.35 && abs(downEnd - -49) < 4.5 && downEnd < 0,
          "max step between two ticks \(f1(down.maxTickStep)) deg (input step 3), ends at \(f1(downEnd)) (input -49)")
}

// 2. Wrap average: 359 and 1 average to 0, never to 180.
do {
    let samples = (0..<40).map { Sample(degrees: $0 % 2 == 0 ? 359 : 1, accuracy: 10) }
    let result = run(samples, tail: 1)
    let last = HeadingFilter.wrap(result.outputs.last!!)
    let far = min(last, 360 - last)
    check("359/1 alternating averages to north", far < 3, "display \(f1(last)) deg, distance from 0: \(f1(far))")
}

// 3. Noise of +-2 around a fixed heading: the display does not move at all.
do {
    var generator = SeededGenerator(seed: 0x5EED_F1ED_0001)
    var samples = [Sample(degrees: 90, accuracy: 8)]
    for _ in 0..<300 { samples.append(Sample(degrees: 90 + Double.random(in: -2...2, using: &generator), accuracy: 8)) }
    let result = run(samples, tail: 1)
    let values = result.outputs.compactMap { $0 }
    let spread = (values.max() ?? 0) - (values.min() ?? 0)
    check("noise of +-2 deg around 90", spread == 0, "display spread over 300 readings: \(f1(spread)) deg (must be 0)")
    // The same around north: +-2 across the 0/360 line.
    var samples2 = [Sample(degrees: 0, accuracy: 8)]
    for _ in 0..<300 { samples2.append(Sample(degrees: HeadingFilter.wrap(Double.random(in: -2...2, using: &generator)), accuracy: 8)) }
    let result2 = run(samples2, tail: 1)
    let values2 = result2.outputs.compactMap { $0 }
    let spread2 = (values2.max() ?? 0) - (values2.min() ?? 0)
    check("noise of +-2 deg around north", spread2 == 0, "display spread over 300 readings: \(f1(spread2)) deg (must be 0)")
}

// 4. A burst of invalid readings: frozen on the last good direction, then resumes without a jump.
do {
    var samples = sweep(from: 100, step: 0, count: 10)
    samples += (0..<20).map { _ in Sample(degrees: 100, accuracy: -1) }      // 2 s of bad (negative) accuracy
    samples += (0..<10).map { _ in Sample(degrees: 250, accuracy: 60) }      // 1 s of large accuracy: the phone moved, readings are junk
    samples += sweep(from: 100, step: 0, count: 10)                          // good again, same direction
    let result = run(samples)
    let frozenRange = 10..<40
    let frozen = frozenRange.allSatisfy { result.states[$0] == .frozen }
    let held = frozenRange.allSatisfy { result.outputs[$0] == 100 }
    let resumed = result.states[40] == .good && result.outputs[40] == 100
    check("burst of invalid readings", frozen && held && resumed && result.maxTickStep == 0,
          "frozen for 3 s: \(frozen), held at 100: \(held), resumed on the same direction without a jump: \(resumed), max step \(f1(result.maxTickStep))")
    // Too long: the engine's 5 s, then no heading at all (the views say the compass is unavailable), never north.
    let long = sweep(from: 100, step: 0, count: 5) + (0..<80).map { _ in Sample(degrees: 100, accuracy: -1) }
    let longRun = run(long)
    let none = longRun.states.last! == HeadingFilter.State.none && longRun.outputs.last! == nil
    let snappedToNorth = longRun.outputs.contains { $0 == 0 }
    check("bad readings past 5 s", none && !snappedToNorth, "ends with no heading: \(none), ever 0: \(snappedToNorth)")
    // After that, a good reading starts again where the phone points.
    let again = run(long + sweep(from: 200, step: 0, count: 3))
    check("recovery after no heading", again.states.last == .good && again.outputs.last! == 200,
          "state \(again.states.last!), display \(again.outputs.last!.map(f1) ?? "nil")")
    // A nil reading (the engine gave up) is no heading at once.
    let nilRun = run(sweep(from: 10, step: 0, count: 5) + [Sample(degrees: nil, accuracy: nil)])
    check("engine says no heading", nilRun.states.last! == HeadingFilter.State.none && nilRun.outputs.last! == nil, "state \(nilRun.states.last!)")
}

// 5. A fast 180 turn: followed within about half a second.
do {
    // The phone turns from 0 to 180 in 0.3 s (readings every 0.1 s: 45, 105, 180), then holds.
    let turn = [Sample(degrees: 0, accuracy: 8), Sample(degrees: 0, accuracy: 8), Sample(degrees: 45, accuracy: 8),
                Sample(degrees: 105, accuracy: 8), Sample(degrees: 180, accuracy: 8)]
    let hold = (0..<10).map { _ in Sample(degrees: 180, accuracy: 8) }
    let result = run(turn + hold)
    // Reading index 4 is when the phone arrives (t = 0.4 s); half a second later is index 9.
    let atHalf = result.outputs[9]!
    let direct = abs(atHalf) <= 190 && atHalf > 0  // never went round the other way
    check("fast 180 turn", abs(atHalf - 180) <= 12 && direct,
          "0.5 s after the phone arrives: display \(f1(atHalf)) (target 180), no reversal: \(direct)")
    let atOne = result.outputs[14]!
    check("fast 180 turn, one second later", abs(atOne - 180) <= 5, "display \(f1(atOne))")
    // And the same turn the other way: 0 -> -180 (readings 315, 255, 180).
    let back = [Sample(degrees: 0, accuracy: 8), Sample(degrees: 0, accuracy: 8), Sample(degrees: 315, accuracy: 8),
                Sample(degrees: 255, accuracy: 8), Sample(degrees: 180, accuracy: 8)]
    let backResult = run(back + hold)
    let backHalf = backResult.outputs[9]!
    check("fast 180 turn the other way", abs(backHalf - -180) <= 12 && backHalf < 0,
          "0.5 s after the phone arrives: display \(f1(backHalf)) (target -180)")
}

// 6. A flat or face-down phone.
do {
    // Held at 60, then put face down while the (junk) readings go to 200, then picked up again.
    var samples = (0..<10).map { _ in Sample(degrees: 60, accuracy: 8) }
    samples += (0..<20).map { _ in Sample(degrees: 200, accuracy: 8, posture: .faceDown) }
    samples += (0..<10).map { _ in Sample(degrees: 60, accuracy: 8, posture: .normal) }
    let result = run(samples)
    let held = (10..<30).allSatisfy { result.outputs[$0] == 60 && result.states[$0] == .frozen }
    check("face-down phone", held && result.states[30] == .good && result.outputs[30] == 60 && result.maxTickStep == 0,
          "frozen on 60 while face down: \(held), good again on pick-up with no jump, max step \(f1(result.maxTickStep))")
    // Flat, face up: a good direction by default (it is how an arrow is followed) ...
    let flat = (0..<10).map { _ in Sample(degrees: 60, accuracy: 8) } + (0..<20).map { _ in Sample(degrees: 120, accuracy: 8, posture: .flat) }
    let flatRun = run(flat, tail: 1)
    check("flat phone, default", flatRun.states.last == .good && abs(flatRun.outputs.last!! - 120) < 4.5,
          "state \(flatRun.states.last!), display \(f1(flatRun.outputs.last!!)) (input 120)")
    // ... and ignored when asked to.
    var strict = HeadingFilter.Config()
    strict.ignoresFlat = true
    let strictRun = run(flat, config: strict, tail: 1)
    check("flat phone, ignoresFlat", strictRun.states.last == .frozen && strictRun.outputs.last! == 60,
          "state \(strictRun.states.last!), display \(f1(strictRun.outputs.last!!)) (frozen on 60)")
    // Posture from gravity.
    let up = HeadingFilter.posture(gravityX: 0, y: 0, z: -1)
    let down = HeadingFilter.posture(gravityX: 0, y: 0.1, z: 0.98)
    let upright = HeadingFilter.posture(gravityX: 0, y: -0.95, z: -0.3)
    check("posture from gravity", up == .flat && down == .faceDown && upright == .normal, "\(up) \(down) \(upright)")
}

// 7. A steady turn at the demo's rate (8 deg/s) is smooth: no stop and go, the step between ticks stays small.
do {
    let turn = (0..<200).map { Sample(degrees: HeadingFilter.wrap(Double($0) * 0.8), accuracy: nil) }
    let result = run(turn, tail: 1)
    check("steady turn at 8 deg/s", result.maxTickStep <= 0.8 + 0.35,
          "max step between 20 Hz ticks \(f1(result.maxTickStep)) deg (rate 8 deg/s is 0.4 per tick)")
}

// 7b. A slow steady turn (3 to 6 deg/s for 20 s) is followed continuously: once the display has
//     started it never stalls for more than a short bound, and never jumps. Readings carry the
//     compass's +-2 deg of noise as well as without it.
func longestStall(_ ticks: [Double]) -> (stall: Double, start: Int) {
    // From the first tick that moved on (the dead band's lead-in at the start is not a stall).
    guard let first = (1..<ticks.count).first(where: { abs(ticks[$0] - ticks[$0 - 1]) > 0.001 }) else { return (.infinity, 0) }
    var longest = 0, current = 0
    for index in first..<ticks.count {
        if abs(ticks[index] - ticks[index - 1]) <= 0.001 { current += 1 } else { current = 0 }
        longest = max(longest, current)
    }
    return (Double(longest) * 0.05, first)
}
do {
    var generator = SeededGenerator(seed: 0x5EED_F1ED_0001)
    for rate in [3.0, 4.5, 6.0] {
        for noisy in [false, true] {
            let turn = (0..<200).map { index -> Sample in    // 20 s of readings, one per 0.1 s
                let jitter = noisy ? Double.random(in: -2...2, using: &generator) : 0
                return Sample(degrees: HeadingFilter.wrap(30 + Double(index) * 0.1 * rate + jitter), accuracy: 8)
            }
            let result = run(turn)
            let (stall, first) = longestStall(result.ticks)
            // Moving, the display is at most the input rate plus the give-back (6 deg/s) plus the
            // smoothing's overshoot of the noise per tick.
            let bound = (rate + 6) * 0.05 + (noisy ? 0.6 : 0.1)
            let moved = result.ticks.last! - result.ticks[first]
            check("slow turn at \(f1(rate)) deg/s\(noisy ? ", noisy" : "")", stall <= 0.25 && result.maxTickStep <= bound && moved > rate * 15,
                  "longest stall after it started \(f1(stall)) s (must be <= 0.25), max step between ticks \(f1(result.maxTickStep)) deg (<= \(f1(bound))), display moved \(f1(moved)) deg of \(f1(rate * 20))")
        }
    }
    // When the turn stops, the dead band holds again: the display settles and stays still.
    var samples = (0..<100).map { Sample(degrees: HeadingFilter.wrap(30 + Double($0) * 0.4), accuracy: 8) }   // 4 deg/s for 10 s
    for _ in 0..<150 { samples.append(Sample(degrees: HeadingFilter.wrap(70 + Double.random(in: -2...2, using: &generator)), accuracy: 8)) }
    let stopped = run(samples)
    let late = Array(stopped.ticks.suffix(150))      // the last 7.5 s
    let spread = (late.max() ?? 0) - (late.min() ?? 0)
    check("turn stops, then holds", spread == 0 && abs(late.last! - 70) < 5,
          "display spread in the last 7.5 s: \(f1(spread)) deg (must be 0), at \(f1(late.last!)) (input around 70)")
}

// 8. Angle helpers.
do {
    let a = HeadingFilter.unwrapped(previous: 358, next: 2)
    let b = HeadingFilter.unwrapped(previous: 2, next: 358)
    let c = HeadingFilter.unwrapped(previous: 725, next: 10)
    check("unwrapped keeps the short way", a == 362 && b == -2 && c == 730, "\(a) \(b) \(c)")
}

print(failures == 0 ? "ALL PASS" : "\(failures) FAILED")
exit(failures == 0 ? 0 : 1)
