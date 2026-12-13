import FriendFinderKit
import Foundation
import Observation
import UserNotifications

/// DEMO model of a queue, plain arithmetic, nothing measured:
///   people ahead = a base from the place's crowd level (quiet 1, moderate 5, busy 13, packed 21)
///                  + count % 4, so two places at the same level differ a little, always the same;
///   position     = people ahead + 1;
///   wait         = position x minutes per person of the place kind (bar 0.8, food 1.2,
///                  toilets 0.4, entrance 0.5), at least 1 minute.
/// A ticket then moves up one position every `secondsPerStep` seconds (a fast demo clock).
enum QueueModel {
    static let secondsPerStep: Double = 2

    static func hasQueue(_ category: PlaceCategory) -> Bool {
        switch category {
        case .bar, .restaurant, .toilets, .entrance: true
        case .stage, .medical, .other: false
        }
    }

    static func startPosition(_ place: Place) -> Int {
        let base: Int
        switch place.level {
        case .quiet: base = 1
        case .moderate: base = 5
        case .busy: base = 13
        case .packed: base = 21
        }
        return base + place.count % 4 + 1
    }

    static func minutes(position: Int, category: PlaceCategory) -> Int {
        let each: Double
        switch category {
        case .bar: each = 0.8
        case .restaurant: each = 1.2
        case .toilets: each = 0.4
        default: each = 0.5
        }
        return max(1, Int((Double(position) * each).rounded()))
    }
}

/// One ticket, kept only in memory: closing the app drops it.
struct QueueTicket: Equatable {
    let placeID: String
    let placeName: String
    let category: PlaceCategory
    let startPosition: Int
    let started: Date

    func position(at date: Date) -> Int {
        let steps = Int(max(0, date.timeIntervalSince(started)) / QueueModel.secondsPerStep)
        return max(1, startPosition - steps)
    }

    func minutes(at date: Date) -> Int { QueueModel.minutes(position: position(at: date), category: category) }

    /// 0 at the start, 1 when it is the person's turn.
    func progress(at date: Date) -> Double {
        startPosition <= 1 ? 1 : Double(startPosition - position(at: date)) / Double(startPosition - 1)
    }
}

@MainActor @Observable
final class QueueCenter {
    static let shared = QueueCenter()
    private(set) var ticket: QueueTicket?
    private static let notificationID = "queue-turn"

    func join(_ place: Place, startPosition: Int? = nil, now: Date = Date()) {
        let start = startPosition ?? QueueModel.startPosition(place)
        ticket = QueueTicket(
            placeID: place.id, placeName: place.name, category: place.category, startPosition: start, started: now
        )
        scheduleTurnNotification(name: place.name, after: Double(max(1, start - 1)) * QueueModel.secondsPerStep)
    }

    func leave() {
        ticket = nil
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [Self.notificationID])
    }

    /// A time-interval trigger, so it also arrives while the app is in the background.
    private func scheduleTurnNotification(name: String, after seconds: Double) {
        let center = UNUserNotificationCenter.current()
        let placeID = ticket?.placeID
        Task {
            #if DEBUG
            let promptsOff = UserDefaults.standard.bool(forKey: "FFNoPrompts")
            #else
            let promptsOff = false
            #endif
            if !promptsOff { _ = try? await center.requestAuthorization(options: [.alert, .sound]) }
            // The prompt may have taken a while: the ticket may be gone, and the turn time is fixed.
            guard let ticket = QueueCenter.shared.ticket, ticket.placeID == placeID else { return }
            let seconds = max(1, Double(max(1, ticket.startPosition - 1)) * QueueModel.secondsPerStep
                - Date().timeIntervalSince(ticket.started))
            let content = UNMutableNotificationContent()
            content.title = QueueStrings.notificationTitle
            content.body = QueueStrings.turnAt(name)
            content.sound = .default
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: seconds, repeats: false)
            try? await center.add(UNNotificationRequest(identifier: Self.notificationID, content: content, trigger: trigger))
        }
    }
}
