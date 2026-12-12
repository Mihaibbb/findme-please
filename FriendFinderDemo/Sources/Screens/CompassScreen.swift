import FriendFinderKit
import SwiftUI

struct CompassScreen: View {
    let model: AppModel
    let friendID: FriendID
    @Environment(\.dismiss) private var dismiss
    @ScaledMetric(relativeTo: .largeTitle) private var distanceSize = 48.0

    private var friend: FriendState? { model.friends.first { $0.id == friendID } }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { timeline in
            ScrollView {
                VStack(spacing: 24) {
                    if let friend {
                        content(for: friend, now: timeline.date)
                    } else {
                        goneContent
                    }
                }
                .frame(maxWidth: .infinity)
                .padding()
            }
        }
        .connectionBanner(model)
        .navigationTitle(friend.map { $0.name.isEmpty ? Strings.unnamedFriend : $0.name } ?? Strings.unnamedFriend)
        .navigationBarTitleDisplayMode(.inline)
    }

    private var goneContent: some View {
        VStack(spacing: 20) {
            Text(Strings.compassFriendGone)
                .font(.title3)
                .multilineTextAlignment(.center)
            Button(Strings.compassBack) { dismiss() }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
        }
        .padding(.top, 40)
    }

    @ViewBuilder
    private func content(for friend: FriendState, now: Date) -> some View {
        if let target = friend.coordinate, let mine = model.me.coordinate {
            let distance = Strings.distance(meters: Geo.distanceMeters(from: mine, to: target))
            let heading = model.me.headingDegrees
            let bearing = Geo.bearingDegrees(from: mine, to: target)
            let angle = Geo.relativeAngle(bearing: bearing, heading: heading ?? 0)
            let freshness = friend.freshness(at: now)
            CompassArrow(angleDegrees: angle, showsNorthMarker: heading == nil, opacity: Self.opacity(for: freshness))
                .frame(width: 240, height: 240)
                .accessibilityElement()
                .accessibilityLabel(Strings.compassArrowLabel(
                    direction: heading == nil
                        ? Strings.direction(bearing: bearing)
                        : Strings.direction(relativeAngle: angle),
                    distance: distance,
                    freshness: freshness.map(Strings.freshnessValue)
                ))
            if heading == nil {
                Text(Strings.compassNoHeadingHint).font(.footnote).foregroundStyle(.secondary)
            }
            Text(distance)
                .font(.system(size: distanceSize, weight: .bold, design: .rounded))
                .lineLimit(1)
                .minimumScaleFactor(0.5)
            details(for: friend, now: now)
        } else {
            Text(friend.coordinate == nil ? Strings.compassNoFriendPosition : Strings.compassNoMyPosition)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .padding(.top, 40)
            details(for: friend, now: now)
        }
    }

    /// A stale position is shown dimmed, so the arrow does not claim more than it knows.
    private static func opacity(for freshness: Freshness?) -> Double {
        switch freshness {
        case .live: 1
        case .recent: 0.65
        case .old: 0.3
        case nil: 0.3
        }
    }

    private func details(for friend: FriendState, now: Date) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let freshness = friend.freshness(at: now) {
                row(Strings.freshnessLabel, Strings.freshnessValue(freshness))
            }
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

#Preview("Poziție veche") {
    NavigationStack {
        CompassScreen(model: AppModel(finder: DemoFriendFinder(name: "Mihai", inGroup: true)), friendID: FriendID(rawValue: 0xB2))
    }
}

#Preview("Prietenul a plecat") {
    NavigationStack {
        CompassScreen(model: AppModel(finder: DemoFriendFinder(name: "Mihai", inGroup: true)), friendID: FriendID(rawValue: 0xEE))
    }
}

#Preview("Bluetooth oprit") {
    NavigationStack {
        CompassScreen(
            model: AppModel(finder: DemoFriendFinder(name: "Mihai", inGroup: true) { $0.bluetooth = .poweredOff }),
            friendID: FriendID(rawValue: 0xA1)
        )
    }
}
