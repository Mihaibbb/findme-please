import FriendFinderKit
import SwiftUI

/// The selected-friend card's one quiet line about the search: "Anunț trimis către Ana", then
/// "Ana a văzut anunțul · acum 5 s". Nothing while no notice is out for this friend.
struct SeekStatusLine: View {
    let center: SeekCenter
    let friend: FriendID
    let name: String

    var body: some View {
        if let state = center.outgoing, state.friend == friend {
            Group {
                if let seenAt = state.seenAt {
                    TimelineView(.periodic(from: .now, by: 1)) { timeline in
                        Label(
                            Strings.seekSeen(name: name, age: Strings.age(seconds: timeline.date.timeIntervalSince(seenAt))),
                            systemImage: "eye.fill"
                        )
                    }
                } else {
                    Label(Strings.seekSent(name: name), systemImage: "paperplane.fill")
                }
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
            .lineLimit(2)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
        }
    }
}
