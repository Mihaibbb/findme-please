import FriendFinderKit
import SwiftUI

/// The card above the panel for the selected friend: how far, how fresh, how the position came,
/// a small arrow toward them, "Vino la mine" and the way to the compass.
struct SelectedFriendCard: View {
    let model: AppModel
    let place: FriendPlace
    let onOpenCompass: () -> Void
    let onClose: () -> Void

    /// What the last evaluation of the close-by rule said; feeds its hysteresis. The card is
    /// rebuilt for each friend (see `.id` at the call site), so it never carries over.
    @State private var wasClose = false
    @Environment(\.dynamicTypeSize) private var typeSize

    private var friend: FriendState { place.friend }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if typeSize.isAccessibilitySize {
                // Large text: one column, the arrow on its own row with its words beside it.
                HStack(alignment: .top) {
                    title.frame(maxWidth: .infinity, alignment: .leading)
                    closeButton
                }
                summary
                pointer(horizontal: true)
            } else {
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        title
                        summary
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    pointer(horizontal: false)
                    closeButton
                }
            }
            actions
        }
        .padding(16)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
        .shadow(color: .black.opacity(0.18), radius: 10, y: 3)
        .accessibilityElement(children: .contain)
        .onChange(of: isClose) { _, close in wasClose = close }
        .onChange(of: friend.isPaused || friend.coordinate == nil) { _, gone in
            if gone { wasClose = false }
        }
    }

    private var title: some View {
        Text(place.name)
            .font(.title3.bold())
            .accessibilityAddTraits(.isHeader)
    }

    private var closeButton: some View {
                Button(action: onClose) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title2)
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(.secondary)
                        .frame(minWidth: 44, minHeight: 44, alignment: .topTrailing)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Strings.cardClose)
    }

    // MARK: Text

    /// Distance and age, freshness and source, or why there is no position. The only part with a
    /// clock, once a second.
    @ViewBuilder
    private var summary: some View {
        if friend.isPaused {
            Text(Strings.compassPaused(name: place.name))
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
        } else if friend.coordinate == nil {
            Text(Strings.cardNoPosition(name: place.name))
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            TimelineView(.periodic(from: .now, by: 1)) { timeline in
                VStack(alignment: .leading, spacing: 2) {
                    Text(headline(now: timeline.date))
                        .font(.headline)
                    if let freshness = friend.freshness(at: timeline.date) {
                        Text(Strings.cardFreshness(freshness))
                            .font(.subheadline)
                            .foregroundStyle(freshness == .live ? .primary : .secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Text(Strings.cardSource(friend.source))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    if model.me.coordinate == nil {
                        Text(Strings.compassNoMyPosition)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func headline(now: Date) -> String {
        let age = friend.updatedAt.map { Strings.age(seconds: now.timeIntervalSince($0)) }
        switch (place.distanceText, age) {
        case let (distance?, age?): return Strings.distanceAndAge(distance: distance, age: age)
        case let (distance?, nil): return distance
        case let (nil, age?): return age
        case (nil, nil): return ""
        }
    }

    // MARK: Arrow

    private var isClose: Bool {
        guard let distance = place.distance else { return false }
        return CloseBy.isClose(
            distance: distance, myAccuracy: model.me.accuracyMeters, friendAccuracy: friend.accuracyMeters,
            freshness: friend.freshness(at: Date()), wasClose: wasClose
        )
    }

    /// The arrow toward the friend, relative to where the phone points; or, when the friend is
    /// close by, the words that say so, because an arrow at that distance is noise.
    @ViewBuilder
    private func pointer(horizontal: Bool) -> some View {
        if let distance = place.distance, let bearing = place.bearing {
            if isClose {
                let layout = horizontal ? AnyLayout(HStackLayout(spacing: 10)) : AnyLayout(VStackLayout(spacing: 2))
                layout {
                    Image(systemName: "person.2.wave.2.fill")
                        .font(.title2)
                        .foregroundStyle(.tint)
                    Text(horizontal ? Strings.closeByTitle(name: place.name) : CloseBy.distanceText(meters: distance))
                        .font(horizontal ? .subheadline : .caption)
                        .foregroundStyle(.secondary)
                }
                .frame(width: horizontal ? nil : 84)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(Strings.closeByTitle(name: place.name)) \(CloseBy.distanceText(meters: distance))")
            } else {
                let heading = model.me.headingDegrees
                let angle = Geo.relativeAngle(bearing: bearing, heading: heading ?? 0)
                let layout = horizontal ? AnyLayout(HStackLayout(spacing: 10)) : AnyLayout(VStackLayout(spacing: 2))
                layout {
                    CompassArrow(angleDegrees: angle, showsNorthMarker: heading == nil, opacity: opacity)
                        .frame(width: 56, height: 56)
                    Text(place.directionText(heading: heading) ?? "")
                        .font(horizontal ? .subheadline : .caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(horizontal ? .leading : .center)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(width: horizontal ? nil : 84)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Strings.compassArrowLabel(
                    direction: place.directionText(heading: heading) ?? "",
                    distance: place.distanceText ?? "",
                    freshness: friend.freshness(at: Date()).map(Strings.freshnessValue)
                ))
            }
        }
    }

    private var opacity: Double {
        switch friend.freshness(at: Date()) {
        case .live: 1
        case .recent: 0.65
        case .old, nil: 0.3
        }
    }

    // MARK: Buttons

    private var actions: some View {
        // The ping center drops the cooldown when it ends, which redraws this; no clock needed.
        let sent = model.pings.isCoolingDown(friend.id, at: Date())
        return VStack(spacing: 8) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    pingButton(sent: sent)
                    compassButton
                }
                VStack(spacing: 10) {
                    pingButton(sent: sent)
                    compassButton
                }
            }
            // Under both buttons, so the one-time line does not push them apart.
            if !model.pings.hasSentPing {
                Text(Strings.pingExplanation(friendName: friend.name.isEmpty ? nil : friend.name, myName: model.status.displayName))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
            }
        }
    }

    private func pingButton(sent: Bool) -> some View {
        PingButton(
            friendName: friend.name.isEmpty ? nil : friend.name,
            myName: model.status.displayName,
            isSent: sent,
            showsExplanation: false
        ) {
            model.pings.send(to: friend.id)
        }
    }

    private var compassButton: some View {
        Button(action: onOpenCompass) {
            Label(Strings.openCompass, systemImage: "location.north.line.fill")
                .lineLimit(1)
                .fixedSize()
        }
        .buttonStyle(.bordered)
        .controlSize(.large)
    }
}

private struct CardPreview: View {
    @State private var model: AppModel
    let index: Int

    init(scene: DemoFriendFinder.Scene = .downtown, index: Int) {
        _model = State(initialValue: AppModel(finder: DemoFriendFinder(name: "Mihai", inGroup: true, scene: scene)))
        self.index = index
    }

    var body: some View {
        let places = FriendPlaces.make(friends: model.friends, me: model.me)
        VStack {
            Spacer()
            if places.indices.contains(index) {
                SelectedFriendCard(model: model, place: places[index], onOpenCompass: {}, onClose: {})
                    .padding()
            }
        }
        .background(Color.teal.opacity(0.3))
    }
}

#Preview("Prieten în direct") {
    CardPreview(index: 1)
}

#Preview("Prieten aproape") {
    CardPreview(scene: .classic, index: 0)
}

#Preview("Prieten în pauză") {
    CardPreview(index: 4)
}
