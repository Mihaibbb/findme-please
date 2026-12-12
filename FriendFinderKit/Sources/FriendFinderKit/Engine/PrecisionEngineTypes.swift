import Foundation

extension FriendFinderEngine {
    /// What became of the precision packets that reached the engine. Numbers only.
    struct PrecisionCounters: Equatable, Sendable {
        /// Handed to the session.
        var handed = 0
        /// Sent by the session through the engine (offers, answers, stops, declines).
        var sent = 0
        /// Arrived from the internet or a bridge: never accepted.
        var notFromBluetooth = 0
        /// Sent more than `maxPrecisionAge` before they arrived.
        var tooOld = 0
        /// Addressed to another member, or built by this one.
        var forOthers = 0
        /// From a member this phone has not heard.
        var notAFriend = 0
        /// Over the per-member rate, or a new offer too soon after the last one.
        var rateLimited = 0
        /// Offers declined because this user paused sharing.
        var declinedWhilePaused = 0
    }

    /// The packets taken from one member in the current window.
    struct PrecisionInboundWindow {
        var start: Date
        var count: Int
    }
}
