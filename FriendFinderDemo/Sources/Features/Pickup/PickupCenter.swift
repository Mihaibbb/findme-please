import Foundation
import Observation
import UserNotifications

/// One product of the demo menu: a name and an SF Symbol. No price.
struct PickupItem: Identifiable, Hashable {
    let name: String
    let symbol: String
    var id: String { name }
}

enum PickupMenu {
    static let items = [
        PickupItem(name: "Meniu crispy", symbol: "fork.knife"),
        PickupItem(name: "Cartofi cu sos", symbol: "carrot.fill"),
        PickupItem(name: "Nuggets", symbol: "flame.fill"),
        PickupItem(name: "Limonadă", symbol: "cup.and.saucer.fill"),
    ]
}

enum PickupPhase: Int, CaseIterable {
    case received, preparing, ready
}

/// An order on this phone: simulated, never sent anywhere.
struct PickupOrder: Equatable {
    let code: String
    let stand: String
    /// The place on the map, to point the way to it.
    let placeID: String?
    let startedAt: Date

    /// The demo clock runs about 20 times faster than the 8 minutes the card says.
    static let readyAfter: TimeInterval = 24
    static let promisedMinutes = 8
    private static let preparingAfter: TimeInterval = 3

    func progress(at date: Date) -> Double {
        min(1, max(0, date.timeIntervalSince(startedAt) / Self.readyAfter))
    }

    func phase(at date: Date) -> PickupPhase {
        let elapsed = date.timeIntervalSince(startedAt)
        return elapsed >= Self.readyAfter ? .ready : (elapsed >= Self.preparingAfter ? .preparing : .received)
    }

    func minutesLeft(at date: Date) -> Int {
        Int((Double(Self.promisedMinutes) * (1 - progress(at: date))).rounded(.up))
    }
}

/// The one order of the demo. Lives for the app's run; the "ready" notification is a time trigger,
/// so it arrives even when the app is in the background.
@MainActor @Observable
final class PickupCenter {
    static let shared = PickupCenter()

    private(set) var order: PickupOrder?
    /// Set by the main screen: selects a place on the map.
    @ObservationIgnored var showWay: ((String) -> Void)?

    private static let notificationID = "pickup-ready"
    private static let alphabet = Array("ABCDEFGHJKMNPQRSTUVWXYZ23456789")

    func place(placeID: String?, startedAt: Date = Date()) {
        let code = String((0..<4).map { _ in Self.alphabet.randomElement()! })
        let new = PickupOrder(code: code, stand: Strings.pickupStand, placeID: placeID, startedAt: startedAt)
        order = new
        scheduleNotification(new)
    }

    func clear() {
        order = nil
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [Self.notificationID])
    }

    private func scheduleNotification(_ order: PickupOrder) {
        guard ProcessInfo.processInfo.environment["XCODE_RUNNING_FOR_PREVIEWS"] != "1" else { return }
        let center = UNUserNotificationCenter.current()
        let content = UNMutableNotificationContent()
        content.title = Strings.pickupNotificationTitle(stand: order.stand)
        content.body = Strings.pickupNotificationBody
        content.threadIdentifier = "pickup"
        content.interruptionLevel = .active
        let seconds = max(1, order.startedAt.addingTimeInterval(PickupOrder.readyAfter).timeIntervalSinceNow)
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: seconds, repeats: false)
        let request = UNNotificationRequest(identifier: Self.notificationID, content: content, trigger: trigger)
        Task {
            #if DEBUG
            let promptsOff = UserDefaults.standard.bool(forKey: "FFNoPrompts")
            #else
            let promptsOff = false
            #endif
            if !promptsOff { _ = try? await center.requestAuthorization(options: [.alert, .sound]) }
            // The prompt may have taken a while: the order may be gone or replaced by another one.
            guard let current = PickupCenter.shared.order, current.code == order.code,
                  current.startedAt == order.startedAt else { return }
            try? await center.add(request)
        }
    }
}
