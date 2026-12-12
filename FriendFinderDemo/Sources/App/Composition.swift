import FriendFinderKit

enum Composition {
    static func makeFriendFinder() -> any FriendFinder {
        // Replaced by the FriendFinderKit factory when the engine lands.
        DemoFriendFinder()
    }
}
