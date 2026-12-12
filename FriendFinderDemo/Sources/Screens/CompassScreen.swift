import FriendFinderKit
import SwiftUI

struct CompassScreen: View {
    let model: AppModel
    let friendID: FriendID

    private var friend: FriendState? { model.friends.first { $0.id == friendID } }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { timeline in
            ScrollView {
                VStack(spacing: 24) {
                    if let friend {
                        content(for: friend, now: timeline.date)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding()
            }
        }
        .navigationTitle(friend.map { $0.name.isEmpty ? Strings.unnamedFriend : $0.name } ?? "")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private func content(for friend: FriendState, now: Date) -> some View {
        if let target = friend.coordinate, let mine = model.me.coordinate {
            let distance = Strings.distance(meters: Geo.distanceMeters(from: mine, to: target))
            let heading = model.me.headingDegrees
            let angle = Geo.relativeAngle(
                bearing: Geo.bearingDegrees(from: mine, to: target),
                heading: heading ?? 0
            )
            CompassArrow(angleDegrees: angle, showsNorthMarker: heading == nil)
                .frame(width: 240, height: 240)
                .accessibilityElement()
                .accessibilityLabel(Strings.compassArrowLabel(distance: distance))
            if heading == nil {
                Text(Strings.compassNoHeadingHint).font(.footnote).foregroundStyle(.secondary)
            }
            Text(distance).font(.system(size: 48, weight: .bold, design: .rounded))
            details(for: friend, now: now)
        } else {
            Text(friend.coordinate == nil ? Strings.compassNoFriendPosition : Strings.compassNoMyPosition)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .padding(.top, 40)
            details(for: friend, now: now)
        }
    }

    private func details(for friend: FriendState, now: Date) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let updatedAt = friend.updatedAt {
                row(Strings.ageLabel, Strings.age(seconds: now.timeIntervalSince(updatedAt)))
            }
            row(Strings.sourceLabel, Strings.source(friend.source))
            if let accuracy = friend.accuracyMeters {
                row(Strings.accuracyLabel, Strings.accuracy(accuracy))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).foregroundStyle(.secondary)
            Spacer()
            Text(value)
        }
        .accessibilityElement(children: .combine)
    }
}

#Preview {
    NavigationStack {
        CompassScreen(model: AppModel(finder: DemoFriendFinder(name: "Mihai", inGroup: true)), friendID: FriendID(rawValue: 0xA1))
    }
}
