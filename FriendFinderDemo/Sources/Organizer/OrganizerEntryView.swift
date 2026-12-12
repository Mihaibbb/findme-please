import FriendFinderKit
import SwiftUI

/// The single entry to everything the organizer sees. The user screens present it from their
/// menu; nothing else in the app refers to organizer screens.
struct OrganizerEntryView: View {
    private let finder: any FriendFinder

    init(finder: any FriendFinder) {
        self.finder = finder
    }

    // Placeholder: replaced by the organizer screens.
    var body: some View {
        Text(Strings.organizerPlaceholder)
    }
}
