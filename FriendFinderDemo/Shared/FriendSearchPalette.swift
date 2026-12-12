import SwiftUI

/// The friends' colours, shared by the map (the app) and the Live Activity (the extension), so a
/// friend has the same colour in both. Never blue (that is me), never grey (an old position), and
/// none of the crowd layer's yellow, orange and plum.
enum FriendSearchPalette {
    static let colors: [Color] = [.purple, .pink, .indigo, .brown, .cyan, .teal, .mint]

    /// The colour at `index`, wrapped into range.
    static func color(at index: Int) -> Color {
        colors[((index % colors.count) + colors.count) % colors.count]
    }
}
