import AudioToolbox
import CoreHaptics
import SwiftUI
import UIKit

/// A vibration clearly stronger than a normal notification, for "someone is looking for you".
///
/// The code that receives a seek notice calls `SeekAlert.fire()` once per notice. It does
/// nothing when the person turned the switch off (`enabledKey`, on by default), when a pattern
/// is already running, or when the last one started less than 10 s ago.
///
/// - With Core Haptics (the phone supports it and the app is in the foreground): about 2.5 s,
///   a soft rumble that grows and three heavy double-thumps of rising strength. The engine is
///   created for the pattern, stopped and released right after it, and rebuilt if the system
///   resets or stops it.
/// - Otherwise (no Core Haptics, the engine fails, or the app runs in the background, for
///   example woken by a Bluetooth event): three `kSystemSoundID_Vibrate` calls 0.7 s apart.
///   That call also works while the app has background execution time.
///
/// Nothing is logged: not who is looking, not where.
@MainActor
final class SeekAlert {
    /// `UserDefaults` key of the "Vibrație puternică când sunt căutat" switch. Missing means on.
    nonisolated static let enabledKey = "ff.strongSeekVibration"
    /// The least time between the starts of two patterns.
    nonisolated static let minimumInterval: TimeInterval = 10

    private static let shared = SeekAlert()

    /// Fires the pattern, unless the switch is off, one is running or one started under 10 s ago.
    static func fire() {
        shared.fire()
    }

    /// Whether a new pattern may start. Pure, so the rules are easy to check.
    nonisolated static func mayFire(
        enabled: Bool, isPlaying: Bool, lastStart: TimeInterval?, now: TimeInterval
    ) -> Bool {
        guard enabled, !isPlaying else { return false }
        guard let lastStart else { return true }
        return now - lastStart >= minimumInterval
    }

    nonisolated static var isEnabled: Bool {
        UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true
    }

    // MARK: State

    private var engine: CHHapticEngine?
    private var isPlaying = false
    /// `ProcessInfo.systemUptime` when the last pattern started; it does not jump with the clock.
    private var lastStart: TimeInterval?
    private var finishTask: Task<Void, Never>?
    private var fallbackTask: Task<Void, Never>?

    private static let patternDuration: TimeInterval = 2.5
    private static let fallbackCount = 3
    private static let fallbackSpacing: Duration = .milliseconds(700)

    private init() {}

    private func fire() {
        let now = ProcessInfo.processInfo.systemUptime
        guard Self.mayFire(enabled: Self.isEnabled, isPlaying: isPlaying, lastStart: lastStart, now: now) else {
            return
        }
        isPlaying = true
        lastStart = now
        if UIApplication.shared.applicationState == .active, playHaptics() {
            return
        }
        playFallback()
    }

    // MARK: Core Haptics

    /// Returns false when haptics cannot be used, so the caller falls back to the vibration.
    private func playHaptics() -> Bool {
        guard CHHapticEngine.capabilitiesForHardware().supportsHaptics else { return false }
        do {
            let engine = try CHHapticEngine()
            engine.playsHapticsOnly = true
            engine.isAutoShutdownEnabled = false
            // Handlers run on an arbitrary queue.
            engine.resetHandler = { [weak self] in
                Task { @MainActor in self?.engineWasReset() }
            }
            engine.stoppedHandler = { [weak self] _ in
                Task { @MainActor in self?.engineStopped() }
            }
            try engine.start()
            let player = try engine.makePlayer(with: Self.makePattern())
            try player.start(atTime: CHHapticTimeImmediate)
            self.engine = engine
            finishTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(Self.patternDuration + 0.3))
                guard !Task.isCancelled else { return }
                self?.finish()
            }
            return true
        } catch {
            engine?.stop()
            engine = nil
            return false
        }
    }

    /// Three heavy double-thumps, each stronger than the last, over a rumble that grows.
    private static func makePattern() throws -> CHHapticPattern {
        var events: [CHHapticEvent] = []
        let starts: [TimeInterval] = [0, 0.85, 1.7]
        let strengths: [Float] = [0.7, 0.85, 1.0]
        for (start, strength) in zip(starts, strengths) {
            for offset in [0.0, 0.16] {
                events.append(CHHapticEvent(
                    eventType: .hapticTransient,
                    parameters: [
                        CHHapticEventParameter(parameterID: .hapticIntensity, value: offset == 0 ? strength : strength * 0.8),
                        CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.4 + 0.2 * strength),
                    ],
                    relativeTime: start + offset
                ))
            }
        }
        events.append(CHHapticEvent(
            eventType: .hapticContinuous,
            parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: 1.0),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.2),
            ],
            relativeTime: 0,
            duration: patternDuration
        ))
        // The rumble's strength rises from a third to full over the pattern.
        let curve = CHHapticParameterCurve(
            parameterID: .hapticIntensityControl,
            controlPoints: [
                .init(relativeTime: 0, value: 0.3),
                .init(relativeTime: patternDuration * 0.5, value: 0.6),
                .init(relativeTime: patternDuration, value: 1.0),
            ],
            relativeTime: 0
        )
        return try CHHapticPattern(events: events, parameterCurves: [curve])
    }

    /// The system reset the engine (for example after an audio interruption). The pattern it was
    /// playing is gone, so a person who must feel it gets the plain vibration instead.
    private func engineWasReset() {
        guard isPlaying else { return }
        abandonHaptics()
        playFallback()
    }

    private func engineStopped() {
        guard isPlaying, engine != nil else { return }
        // Stopped before the pattern ended (the app went to the background, for example).
        abandonHaptics()
        playFallback()
    }

    private func abandonHaptics() {
        finishTask?.cancel()
        finishTask = nil
        engine?.resetHandler = {}
        engine?.stoppedHandler = { _ in }
        engine?.stop()
        engine = nil
    }

    private func finish() {
        engine?.resetHandler = {}
        engine?.stoppedHandler = { _ in }
        engine?.stop()
        engine = nil
        finishTask = nil
        isPlaying = false
    }

    // MARK: Fallback

    private func playFallback() {
        fallbackTask?.cancel()
        fallbackTask = Task { @MainActor [weak self] in
            for index in 0..<Self.fallbackCount {
                guard !Task.isCancelled else { return }
                AudioServicesPlaySystemSound(kSystemSoundID_Vibrate)
                if index < Self.fallbackCount - 1 {
                    try? await Task.sleep(for: Self.fallbackSpacing)
                }
            }
            self?.fallbackTask = nil
            self?.isPlaying = false
        }
    }
}

// MARK: - Setting

extension Strings {
    static let seekVibrationSetting = "Vibrație puternică când sunt căutat"
    static let seekVibrationFootnote = "Trei serii de vibrații, mai tari decât la o notificare obișnuită, când un prieten te caută."
}

/// The switch for the "…" menu. Works inside a `Menu` (it shows as a checkmark item) and in a
/// form. On by default.
struct SeekAlertSettingRow: View {
    @AppStorage(SeekAlert.enabledKey) private var enabled = true

    var body: some View {
        Toggle(isOn: $enabled) {
            Label(Strings.seekVibrationSetting, systemImage: "iphone.radiowaves.left.and.right")
        }
        .accessibilityHint(Strings.seekVibrationFootnote)
    }
}

#Preview {
    Form {
        Section { SeekAlertSettingRow() } footer: { Text(Strings.seekVibrationFootnote) }
    }
}
