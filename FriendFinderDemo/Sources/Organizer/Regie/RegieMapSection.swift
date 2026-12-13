import FriendFinderKit
import SwiftUI

// HARTĂ.

/// The crowd map (dust map and mesh simulation) is a full-screen page with its own close button;
/// it stays exactly as it is and opens from here.
struct RegieMapSection: View {
    let finder: any FriendFinder

    var body: some View {
        VStack(spacing: 16) {
            RegieCard {
                RegieCardTitle(title: RegieStrings.mapTitle)
                Text(RegieStrings.mapNote).font(.subheadline).foregroundStyle(ShellPalette.onHeroSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            CrowdMapEntryCard(finder: finder)
        }
    }
}
