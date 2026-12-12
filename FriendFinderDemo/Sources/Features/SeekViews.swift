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

/// The banner for a friend who is looking for me, in the style of the ping banner, with the two
/// answers.
struct SeekBannerView: View {
    let banner: SeekBanner
    let onShow: () -> Void
    let onAcknowledge: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(Strings.seekIncomingTitle(name: banner.name))
                .font(.headline)
            HStack(spacing: 10) {
                Button(Strings.seekShowMe, action: onShow)
                    .buttonStyle(.borderedProminent)
                Button(Strings.seekAcknowledge, action: onAcknowledge)
                    .buttonStyle(.bordered)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal)
        .padding(.vertical, 12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        .shadow(radius: 8, y: 2)
        .accessibilityElement(children: .contain)
        .accessibilityAction(.escape, onAcknowledge)
    }
}

/// Where the banner appears: the top of the screen, next to the ping banner.
struct SeekBannerSlot: View {
    let model: AppModel

    var body: some View {
        Group {
            if let banner = model.seeks.banner {
                SeekBannerView(
                    banner: banner,
                    onShow: { model.seeks.show(banner.friend) },
                    onAcknowledge: { model.seeks.acknowledge(banner.friend) }
                )
                .padding(.horizontal)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.default, value: model.seeks.banner)
    }
}

#Preview("Te caută") {
    SeekBannerView(banner: SeekBanner(friend: FriendID(rawValue: 0xA1), name: "Ana"), onShow: {}, onAcknowledge: {})
        .padding()
}
