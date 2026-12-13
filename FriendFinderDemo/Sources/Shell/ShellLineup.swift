import SwiftUI

/// "Line-up": the programme. It is FindMe's `FindMeLineupView`, the same programme the
/// Anunțuri tab shows, with the organizer's signed changes applied by themselves.
struct ShellLineupScreen: View {
    let configuration: FindMeConfiguration

    var body: some View {
        NavigationStack {
            FindMeLineupView(configuration: configuration)
                .navigationTitle(ShellStrings.lineupTitle)
                .navigationBarTitleDisplayMode(.inline)
        }
    }
}
