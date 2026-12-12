import Foundation

/// Whether our server answers, as far as the phone can tell. Pure: the model feeds it what it
/// sees and reads `isReachable`; nothing here touches the network or the clock.
///
/// Evidence comes from more than one place, and the newest wins:
/// - the phone's internet state changing (it is the best guess before any call);
/// - a call to the server that succeeded or failed (statistics, saving or deleting a place);
/// - a list of places that arrived after the last bad news, which only a server answer can bring.
///
/// That last one is what lets the Places tab recover by itself: the statistics are fetched only
/// while the dashboard is on screen, but the places keep arriving whichever tab is open.
struct ServerReachability: Equatable {
    private(set) var isReachable = false
    /// Places fetched before this say nothing about now: when this model started, or when the
    /// server last failed to answer.
    private var floor: Date

    /// - Parameter now: when the model starts; a list of places older than this is not news.
    init(now: Date) {
        floor = now
    }

    /// The internet state changed (or arrived for the first time). Losing it is also a reason to
    /// distrust the lists fetched until now.
    mutating func internetChanged(to reachable: Bool, at now: Date) {
        isReachable = reachable
        if !reachable { floor = now }
    }

    /// A call to the server returned an answer; even a refusal is an answer.
    mutating func serverAnswered() {
        isReachable = true
    }

    /// A call to the server could not be completed.
    mutating func serverFailed(at now: Date) {
        isReachable = false
        floor = now
    }

    /// A list of places arrived; `updatedAt` is when the package fetched it from the server.
    mutating func placesArrived(updatedAt: Date?) {
        guard let updatedAt, updatedAt > floor else { return }
        isReachable = true
    }
}
