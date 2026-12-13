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
        VStack(alignment: .leading, spacing: compact ? 10 : 12) {
            if compact {
                // Large text: one row with the name, the distance and a small arrow; the details
                // that explain the position are in the compass.
                HStack(alignment: .center, spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        title
                        compactSummary
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    pointer
                    closeButton
                }
            } else {
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        title
                        summary
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    pointer
                    closeButton
                }
            }
            SeekStatusLine(center: model.seeks, friend: friend.id, name: place.name)
            actions
        }
        .padding(compact ? 12 : 16)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
        .shadow(color: .black.opacity(0.18), radius: 10, y: 3)
        .accessibilityElement(children: .contain)
        .onChange(of: isClose) { _, close in wasClose = close }
        .onChange(of: friend.isPaused || friend.coordinate == nil) { _, gone in
            if gone { wasClose = false }
        }
    }

    /// Accessibility text sizes get the compact card, so the map stays usable above it.
    private var compact: Bool { typeSize.isAccessibilitySize }

    private var title: some View {
        Text(place.name)
            .ffHeading(compact ? 17 : 20, relativeTo: compact ? .headline : .title3, uppercase: false)
            .lineLimit(compact ? 1 : 2)
            .accessibilityAddTraits(.isHeader)
    }

    /// The compact card's one line: distance and age, or why there is none.
    @ViewBuilder
    private var compactSummary: some View {
        if friend.isPaused {
            Text(Strings.paused).font(.subheadline).foregroundStyle(.secondary)
        } else if friend.coordinate == nil {
            Text(Strings.noPosition).font(.subheadline).foregroundStyle(.secondary)
        } else {
            TimelineView(.periodic(from: .now, by: 1)) { timeline in
                Text(headline(now: timeline.date))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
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
        } else if friend.coordinate == nil, !place.usesProximity {
            Text(Strings.cardNoPosition(name: place.name))
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            TimelineView(.periodic(from: .now, by: 1)) { timeline in
                VStack(alignment: .leading, spacing: 2) {
                    Text(headline(now: timeline.date))
                        .ffNumeric(19, relativeTo: .headline)
                    if let walking = place.walkingText {
                        Text(walking).ffLabel(large: true).foregroundStyle(.secondary)
                    }
                    if let freshness = friend.freshness(at: timeline.date) {
                        Text(Strings.cardFreshness(freshness))
                            .ffLabel(large: true)
                            .foregroundStyle(freshness == .live ? .primary : .secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Text(place.isPrecise ? Strings.cardSourcePrecise : place.usesProximity ? Strings.cardSourceProximity : Strings.cardSource(friend.source))
                        .ffLabel(large: true)
                        .foregroundStyle(.secondary)
                    VenueLine(friend: friend)
                    if model.me.coordinate == nil {
                        Text(Strings.compassNoMyPosition)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .accessibilityElement(children: .combine)
            }
            if model.me.coordinate != nil, !isClose {
                NoHeadingNote(heading: model.heading)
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
    private var pointer: some View {
        if let distance = place.distance, let bearing = place.bearing {
            FriendPointer(
                place: place, distance: distance, bearing: bearing, heading: model.heading,
                isClose: isClose, opacity: opacity, compact: compact
            )
        }
    }

    private var opacity: Double {
        switch friend.freshness(at: Date()) {
        case .live: 1
        case .recent: 0.65
        case .old, nil: 0.45  // Still visible on the dark card.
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
            // Under both buttons, so the one-time line does not push them apart. Left out of the
            // compact card: the compass says it again.
            if !model.pings.hasSentPing && !compact {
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
        .buttonStyle(.ffGlass)
        .controlSize(compact ? .regular : .large)
    }
}

/// The small arrow of the card, or, under the GPS limit, the distance alone, because an arrow
/// there would be noise. The arrow is `SmallDirectionArrow`, which redraws on every heading value.
private struct FriendPointer: View {
    let place: FriendPlace
    let distance: Double
    let bearing: Double
    let heading: HeadingState
    let isClose: Bool
    let opacity: Double
    let compact: Bool

    var body: some View {
        if isClose {
            let text = CloseBy.distanceText(meters: distance)
            VStack(spacing: 2) {
                Image(systemName: "dot.radiowaves.left.and.right")
                    .font(compact ? .title3 : .title2)
                    .foregroundStyle(.tint)
                if !compact {
                    Text(text)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
            }
            .frame(width: compact ? 44 : 84)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(Strings.closeByTitle(name: place.name)) \(text)")
        } else if compact {
            // No room for words beside the arrow on the compact card; VoiceOver still reads them.
            SmallDirectionArrow(
                heading: heading, bearing: bearing, targetName: place.name, opacity: opacity, compact: true, showsWords: false
            )
        } else {
            SmallDirectionArrow(heading: heading, bearing: bearing, targetName: place.name, opacity: opacity)
        }
    }
}

private struct CardPreview: View {
    @State private var model: AppModel
    let index: Int

    init(scene: DemoFriendFinder.Scene = .downtown, hasHeading: Bool = true, index: Int) {
        _model = State(initialValue: AppModel(finder: DemoFriendFinder(name: "Mihai", inGroup: true, scene: scene, hasHeading: hasHeading)))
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
        .background(BrandTheme.active.highlight.opacity(0.3))
    }
}

#Preview("Prieten în direct") {
    CardPreview(index: 1)
}

#Preview("Fără busolă") {
    CardPreview(hasHeading: false, index: 1)
}

#Preview("Prieten aproape") {
    CardPreview(scene: .classic, index: 0)
}

#Preview("Prieten în pauză") {
    CardPreview(index: 4)
}
