import SwiftUI

/// The row on the friends screen that says "you are sharing" and offers a pause.
struct SharingMenu: View {
    let model: AppModel

    var body: some View {
        Menu {
            Button(Strings.pause15) { model.pauseSharing(.quarterHour) }
            Button(Strings.pause60) { model.pauseSharing(.hour) }
            Button(Strings.pauseUntilResumed) { model.pauseSharing(.untilResumed) }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "location.fill").foregroundStyle(.green)
                Text(Strings.sharingOn).foregroundStyle(.primary)
                Spacer()
                Text(Strings.pauseMenu)
                Image(systemName: "pause.circle")
            }
            .contentShape(Rectangle())
        }
        .accessibilityElement(children: .combine)
    }
}

/// Pinned above the friends while sharing is paused, with the time it resumes, if known.
struct PausedBanner: View {
    let model: AppModel

    var body: some View {
        if !model.status.isSharing {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(Strings.pausedBannerTitle).font(.subheadline.weight(.semibold))
                    if let resumes = model.status.sharingResumesAt {
                        Text(Strings.pausedUntil(resumes)).font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Button(Strings.resume) { model.resumeSharing() }
                    .buttonStyle(.borderedProminent)
            }
            .padding(.horizontal)
            .padding(.vertical, 10)
            .background(.yellow.opacity(0.3))
            .accessibilityElement(children: .contain)
        }
    }
}

/// A dismissible hint to upgrade location to "Always", for people who chose "While Using".
struct LocationUpgradeHint: View {
    let onOpenSettings: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 10) {
                Text(Strings.locationHint).font(.subheadline)
                Button(Strings.openSettings, action: onOpenSettings)
                    .buttonStyle(.bordered)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: onDismiss) {
                Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Strings.dismiss)
        }
    }
}

extension View {
    /// Pins the paused banner above the view, inside the safe area.
    func pausedBanner(_ model: AppModel) -> some View {
        safeAreaInset(edge: .top, spacing: 0) { PausedBanner(model: model) }
    }
}

#Preview("În pauză") {
    FriendsScreen(model: AppModel(
        finder: DemoFriendFinder(name: "Mihai", inGroup: true) {
            $0.isSharing = false
            $0.sharingResumesAt = Date().addingTimeInterval(15 * 60)
        }
    ))
}

#Preview("În pauză fără oră") {
    FriendsScreen(model: AppModel(
        finder: DemoFriendFinder(name: "Mihai", inGroup: true) { $0.isSharing = false }
    ))
}

#Preview("Indiciu locație") {
    LocationUpgradeHint(onOpenSettings: {}, onDismiss: {}).padding()
}
