import ActivityKit
import SwiftUI
import WidgetKit

/// What the three Live Activity layouts share: whether the position is old, and the pieces each
/// layout assembles (the arrow, the distance, the one line under them, the initial badge).
struct FriendSearchDisplay {
    let attributes: FriendSearchAttributes
    let state: FriendSearchAttributes.ContentState
    /// `context.isStale`: the app set `staleDate` 60 s ahead and has not updated since, because it
    /// is in the background or was closed.
    let isStale: Bool

    /// The same limit as the app's "old" freshness (`FreshnessThresholds.standard.recentMaxAge`,
    /// 10 minutes): a position older than this is drawn grey even in a fresh update.
    static let oldFixSeconds = 600

    var isOld: Bool { isStale || state.fixAgeSeconds >= Self.oldFixSeconds }
    var color: Color { isOld ? .gray : FriendSearchPalette.color(at: attributes.colorIndex) }
    var initial: String { WidgetStrings.initial(of: attributes.friendName) }

    var distanceText: String {
        state.distanceMeters.map { WidgetStrings.distance(meters: $0) } ?? WidgetStrings.noDistance
    }

    /// The one line: "poziție de acum 20 s", or "poziție veche"; "· a văzut anunțul" when the
    /// friend saw the notice. Without an arrow, the direction in words comes first.
    var detailLine: String {
        var parts: [String] = []
        if state.arrowDegrees == nil, !state.compassWord.isEmpty { parts.append(state.compassWord) }
        if isOld {
            parts.append(WidgetStrings.staleFix)
        } else if state.precise {
            parts.append(WidgetStrings.precise)
        } else {
            parts.append(WidgetStrings.fixAge(seconds: state.fixAgeSeconds))
        }
        if state.seen { parts.append(WidgetStrings.seen) }
        return parts.joined(separator: " · ")
    }

    var accessibilitySummary: String {
        [attributes.friendName, state.distanceMeters == nil ? nil : distanceText, detailLine]
            .compactMap { $0 }.joined(separator: ", ")
    }
}

/// The arrow toward the friend, turned by `arrowDegrees`; a dash when there is none.
struct FriendSearchArrow: View {
    let display: FriendSearchDisplay
    var size: CGFloat = 20

    var body: some View {
        if let degrees = display.state.arrowDegrees {
            Image(systemName: "location.north.fill")
                .font(.system(size: size, weight: .bold))
                .foregroundStyle(display.color)
                .rotationEffect(.degrees(degrees))
                .frame(width: size * 1.3, height: size * 1.3)
                .accessibilityHidden(true)
        } else {
            Image(systemName: "minus")
                .font(.system(size: size * 0.8, weight: .bold))
                .foregroundStyle(.secondary)
                .frame(width: size * 1.3, height: size * 1.3)
                .accessibilityHidden(true)
        }
    }
}

/// The friend's initial on their colour, as in the map's markers.
struct FriendSearchBadge: View {
    let display: FriendSearchDisplay
    var size: CGFloat = 34

    var body: some View {
        Text(display.initial)
            .font(.system(size: size * 0.5, weight: .bold, design: .rounded))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(display.color, in: Circle())
            .accessibilityHidden(true)
    }
}

/// The distance, grey when the position is old.
struct FriendSearchDistance: View {
    let display: FriendSearchDisplay
    var font: Font = .headline

    var body: some View {
        Text(display.distanceText)
            .font(font.weight(.semibold))
            .monospacedDigit()
            .foregroundStyle(display.isOld ? Color.gray : Color.primary)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
    }
}

/// The lock screen banner (also what a phone without a Dynamic Island shows at the top).
struct FriendSearchLockScreen: View {
    let display: FriendSearchDisplay

    var body: some View {
        HStack(spacing: 12) {
            FriendSearchBadge(display: display, size: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(display.attributes.friendName)
                    .font(.headline)
                    .lineLimit(1)
                Text(display.detailLine)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 8)
            VStack(spacing: 2) {
                FriendSearchArrow(display: display, size: 30)
                FriendSearchDistance(display: display)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(display.accessibilitySummary)
    }
}

struct FriendSearchLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: FriendSearchAttributes.self) { context in
            FriendSearchLockScreen(display: .init(attributes: context.attributes, state: context.state, isStale: context.isStale))
        } dynamicIsland: { context in
            let display = FriendSearchDisplay(
                attributes: context.attributes, state: context.state, isStale: context.isStale
            )
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    FriendSearchArrow(display: display, size: 38)
                        .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.center) {
                    HStack(spacing: 8) {
                        FriendSearchBadge(display: display, size: 26)
                        Text(context.attributes.friendName)
                            .font(.headline)
                            .lineLimit(1)
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    FriendSearchDistance(display: display, font: .title3)
                        .padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    Text(display.detailLine)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                        .accessibilityLabel(display.accessibilitySummary)
                }
            } compactLeading: {
                FriendSearchArrow(display: display, size: 16)
            } compactTrailing: {
                FriendSearchDistance(display: display, font: .caption)
                    .frame(maxWidth: 52)
            } minimal: {
                FriendSearchArrow(display: display, size: 16)
            }
            .keylineTint(display.color)
        }
    }
}
