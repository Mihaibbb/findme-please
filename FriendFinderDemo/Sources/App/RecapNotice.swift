import Foundation
import UserNotifications

/// The local notification "Recap-ul tău <festival> e gata". It reuses the app's one notification
/// delegate and permission (`PingCenter`); a tap opens the recap (`PingCenter.openRecap`). The
/// demo schedules it a few seconds ahead by the launch argument `-FFRecapNotify YES` and by the
/// row "Trimite notificarea de recap" in Profil (debug builds). Nothing leaves the phone.
enum RecapNotice {
    nonisolated static let userInfoKey = "recapReady"
    private static let identifier = "recap-ready"

    /// Asks for permission when it was never asked, then schedules the notification `seconds`
    /// from now. Does nothing when notifications are refused.
    @MainActor
    static func schedule(festival: String, in seconds: TimeInterval, pings: PingCenter) async {
        guard ProcessInfo.processInfo.environment["XCODE_RUNNING_FOR_PREVIEWS"] != "1" else { return }
        if pings.notificationPermission != .allowed { await pings.requestAuthorization() }
        guard pings.notificationPermission == .allowed else { return }
        let content = UNMutableNotificationContent()
        content.title = ShellStrings.recapNotificationTitle(festival)
        content.body = ShellStrings.recapNotificationBody
        content.sound = .default
        content.userInfo = [userInfoKey: true]
        let request = UNNotificationRequest(
            identifier: identifier, content: content,
            trigger: UNTimeIntervalNotificationTrigger(timeInterval: max(1, seconds), repeats: false)
        )
        _ = try? await UNUserNotificationCenter.current().add(request)
    }
}
