import AudioToolbox
import UIKit

/// The app's one place for ordinary haptics, so every screen and center vibrates the same way.
/// The strong pattern for "someone is looking for you" is a different thing and stays in
/// `Features/Seek/SeekAlert.swift`; nothing here repeats it.
///
/// - `notice()`: one notification haptic, for something small that arrived (a ping, an
///   announcement, a friend who saw the search).
/// - `announcement(urgent:)`: `notice()` for a normal announcement; for an urgent one a stronger
///   double, an error haptic with the system vibration, again a second later, so it is felt
///   in a pocket.
///
/// Call it only while the app is in front; a phone in a pocket is reached by the notification.
/// Nothing is logged.
@MainActor
enum Haptics {
    /// The gap between the two shocks of an urgent announcement.
    static let urgentGap: Duration = .seconds(1)

    private static var secondShock: Task<Void, Never>?

    static func notice() {
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }

    static func announcement(urgent: Bool) {
        guard urgent else { return notice() }
        shock()
        secondShock?.cancel()
        secondShock = Task { @MainActor in
            try? await Task.sleep(for: urgentGap)
            guard !Task.isCancelled else { return }
            shock()
        }
    }

    private static func shock() {
        UINotificationFeedbackGenerator().notificationOccurred(.error)
        AudioServicesPlaySystemSound(kSystemSoundID_Vibrate)
    }
}
