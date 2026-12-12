import FriendFinderKit
import FriendFinderNostr

/// The one place where the app chooses which `FriendFinder` it runs on.
enum Composition {
    static func makeFriendFinder() -> any FriendFinder {
        FriendFinderFactory.make(internet: NostrInternetTransport())
    }
}
