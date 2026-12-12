import FriendFinderKit
import SwiftUI

/// The announcement composer on its own, in a sheet: the same screen the organizer panel has as
/// its third tab, opened straight from the Profil page. It reads the organizer streams while it
/// is on screen.
struct OrganizerComposerSheet: View {
    @State private var model: OrganizerModel

    init(finder: any FriendFinder) {
        _model = State(initialValue: OrganizerModel(finder: finder))
    }

    var body: some View {
        OrganizerAnnouncementsScreen(model: model, debugScroll: nil)
            .onAppear {
                model.start()
                #if DEBUG
                OrganizerComposerSelfCheck.runIfRequested()
                #endif
            }
            .onDisappear { model.stop() }
    }
}

#Preview("Compunere anunț") {
    OrganizerComposerSheet(finder: {
        let finder = DemoFriendFinder(name: "Mihai", inGroup: true, scene: .downtown)
        _ = finder.unlockOrganizer(code: DemoFriendFinder.organizerCode)
        return finder
    }())
}
