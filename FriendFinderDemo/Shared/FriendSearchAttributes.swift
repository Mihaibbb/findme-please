import ActivityKit
import Foundation

/// The Live Activity shown while the person looks for one friend: on the lock screen and, on
/// phones that have it, in the Dynamic Island. Compiled into both the app and the widget
/// extension, so it needs nothing but Foundation and ActivityKit.
///
/// Privacy: the activity is visible on a locked phone, so it carries the friend's first name
/// only, a distance and a direction. Never a coordinate.
struct FriendSearchAttributes: ActivityAttributes, Equatable {
    struct ContentState: Codable, Hashable {
        /// Metres from me to the friend; `nil` when either position is unknown.
        var distanceMeters: Double?
        /// Where to turn, degrees clockwise from the top of the phone, as the card's small arrow
        /// computes it. `nil` when the phone gives no heading, when there is no direction (close
        /// by, no position), and then `compassWord` says it in words.
        var arrowDegrees: Double?
        /// The direction in words ("spre nord-est"), shown when `arrowDegrees` is `nil`.
        var compassWord: String
        /// How old the friend's position was when this update was made, in seconds.
        var fixAgeSeconds: Int
        /// The friend saw the "te caută" notice.
        var seen: Bool
        /// The distance and direction come from ultra-wideband ranging, not from GPS.
        var precise: Bool
    }

    /// The friend's first name only.
    let friendName: String
    /// The friend's colour on the map: an index into `FriendSearchPalette`.
    let colorIndex: Int
}
