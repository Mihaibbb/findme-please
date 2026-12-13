import SwiftUI

/// The compass screens' arrow over its rose, the direction in words under it and, when the phone
/// gives no heading, the one line that says so.
///
/// It reads the heading in its own body, so every heading value that reaches `HeadingState`
/// redraws this view at once, with no clock and no new GPS fix needed, and redraws nothing else.
struct DirectionDial: View {
    let heading: HeadingState
    /// Degrees clockwise from north, from me to the target.
    let bearing: Double
    /// For VoiceOver: "Săgeata spre Ana".
    let targetName: String
    var opacity = 1.0

    var body: some View {
        let degrees = heading.degrees
        let words = Strings.direction(bearing: bearing, heading: degrees)
        VStack(spacing: 14) {
            // Driven by the filter's continuous angle, never by the raw 0-360 value.
            CompassArrow(bearing: bearing, heading: heading.continuous, opacity: opacity)
                .frame(width: 240, height: 240)
                .accessibilityElement()
                .accessibilityLabel(Strings.arrowLabel(target: targetName))
                .accessibilityValue(words)
                .accessibilityAddTraits(.updatesFrequently)
            Text(words)
                .font(.title2.weight(.semibold))
                .accessibilityHidden(true)
            if degrees == nil {
                Label(Strings.compassNoHeadingHint, systemImage: "location.north.circle")
                    .font(.callout)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(.orange.opacity(0.15), in: RoundedRectangle(cornerRadius: 12))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// The small arrow of the friend and place cards, with the direction in words under it (or
/// beside it, `compact`). Reads the heading in its own body, like `DirectionDial`.
struct SmallDirectionArrow: View {
    let heading: HeadingState
    let bearing: Double
    let targetName: String
    var opacity = 1.0
    var compact = false
    /// False on the friend's compact card, which has room for the arrow alone.
    var showsWords = true

    var body: some View {
        let degrees = heading.degrees
        let words = Strings.direction(bearing: bearing, heading: degrees)
        let layout = compact ? AnyLayout(HStackLayout(spacing: 10)) : AnyLayout(VStackLayout(spacing: 2))
        layout {
            CompassArrow(bearing: bearing, heading: heading.continuous, opacity: opacity)
                .frame(width: compact ? 44 : 56, height: compact ? 44 : 56)
            if showsWords {
                Text(words)
                    .font(compact ? .subheadline : .caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(compact ? .leading : .center)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(width: compact ? nil : 84)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Strings.arrowLabel(target: targetName))
        .accessibilityValue(words)
        .accessibilityAddTraits(.updatesFrequently)
    }
}

/// The cards' short line for a phone that gives no heading, shown only then. Reads the heading in
/// its own body.
struct NoHeadingNote: View {
    let heading: HeadingState

    var body: some View {
        if heading.degrees == nil {
            Text(Strings.cardNoHeading)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

#Preview("Cu busolă") {
    DirectionDial(heading: HeadingState(degrees: 40), bearing: 130, targetName: "Ana").padding()
}

#Preview("Fără busolă") {
    DirectionDial(heading: HeadingState(degrees: nil), bearing: 130, targetName: "Ana").padding()
}

#Preview("Mică") {
    VStack(spacing: 20) {
        SmallDirectionArrow(heading: HeadingState(degrees: 300), bearing: 20, targetName: "Ana")
        SmallDirectionArrow(heading: HeadingState(degrees: nil), bearing: 20, targetName: "Ana", compact: true)
        NoHeadingNote(heading: HeadingState(degrees: nil))
    }
    .padding()
}
