import UIKit
import FriendFinderKit
import SwiftUI

extension CrowdLevel {
    /// The colour of a level in organizer mode; always shown with its word, never alone.
    var organizerColor: Color {
        switch self {
        case .quiet: .green
        case .moderate: .yellow
        case .busy: .orange
        case .packed: .red
        }
    }
}

extension PlaceCategory {
    var symbolName: String {
        switch self {
        case .restaurant: "fork.knife"
        case .bar: "wineglass"
        case .stage: "music.mic"
        case .entrance: "door.left.hand.open"
        case .toilets: "toilet"
        case .medical: "cross.case"
        case .other: "mappin"
        }
    }
}

extension AnnouncementKind {
    var symbolName: String {
        switch self {
        case .information: "info.circle.fill"
        case .scheduleChange: "clock.badge.exclamationmark.fill"
        case .weather: "cloud.rain.fill"
        case .urgent: "exclamationmark.triangle.fill"
        }
    }

    var color: Color {
        switch self {
        case .information: BrandTheme.active.accent
        case .scheduleChange: BrandTheme.active.warm
        case .weather: Color.primary.opacity(0.7)
        case .urgent: .red
        }
    }
}

extension Color {
    /// Card fill on a grouped background; unlike `.background`, it stays visible in dark mode.
    /// In the dark appearance it is #1A1A1A, Nibiru's own card grey.
    static let organizerCard = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 26 / 255, green: 26 / 255, blue: 26 / 255, alpha: 1)
            : .secondarySystemGroupedBackground
    })
}

/// A coloured dot, the level's word and the count, for example "● aglomerat · 12 telefoane",
/// under a place or zone name. A count of 0 means the server hides it below its minimum.
struct CrowdLevelLine: View {
    let level: CrowdLevel
    let count: Int

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Circle()
                .fill(level.organizerColor)
                .frame(width: 9, height: 9)
                .accessibilityHidden(true)
            let word = Text(OrganizerStrings.level(level)).fontWeight(.semibold)
            let phones = Text("· \(OrganizerStrings.placeCount(count))").foregroundStyle(.secondary)
            Text("\(word) \(phones)")
        }
        .font(.subheadline)
    }
}

/// Icon beside the text, or above it at accessibility text sizes so the text keeps the width.
struct IconRowLayout<Icon: View, Content: View>: View {
    @ViewBuilder let icon: Icon
    @ViewBuilder let content: Content
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
        layout {
            icon
            content
        }
    }
}

/// A place's category symbol in a tinted circle.
struct PlaceCategoryIcon: View {
    let category: PlaceCategory
    @ScaledMetric(relativeTo: .body) private var scaledSize = 34.0
    /// Grows with the text, but not past this, so the name keeps the width.
    private static let maximumSize = 48.0

    var body: some View {
        let size = min(scaledSize, Self.maximumSize)
        Image(systemName: category.symbolName)
            .font(.system(size: size * 0.48))
            .foregroundStyle(Color.primary)
            .frame(width: size, height: size)
            .background(Color.primary.opacity(0.12), in: Circle())
            .accessibilityHidden(true)
    }
}

/// An announcement as a phone shows it: kind, text and how long it is valid.
struct AnnouncementCard: View {
    let kind: AnnouncementKind
    let text: String
    let expiresAt: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label {
                Text(OrganizerStrings.kind(kind))
                    .ffHeading(15, relativeTo: .headline)
            } icon: {
                Image(systemName: kind.symbolName)
                    .foregroundStyle(kind.color)
            }
            Text(text.isEmpty ? OrganizerStrings.previewEmptyText : text)
                .font(.body)
                .foregroundStyle(text.isEmpty ? .secondary : .primary)
                .fixedSize(horizontal: false, vertical: true)
            Text("\(OrganizerStrings.fromOrganizer) · \(OrganizerStrings.validUntil(expiresAt))")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Color.organizerCard, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(kind.color.opacity(0.6), lineWidth: kind == .urgent ? 2 : 1)
        }
        .accessibilityElement(children: .combine)
    }
}

/// A short status line with a symbol, for loading, empty and error states.
struct OrganizerNote: View {
    let text: String
    var systemImage = "info.circle"
    var tint: Color = .secondary

    var body: some View {
        Label {
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: systemImage)
                .foregroundStyle(tint)
        }
        .font(.subheadline)
        .foregroundStyle(.secondary)
    }
}

/// Close button for the sheet's navigation bars.
struct OrganizerCloseButton: ToolbarContent {
    @Environment(\.dismiss) private var dismiss

    var body: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button(OrganizerStrings.close) { dismiss() }
        }
    }
}

/// For previews: a model on the demo finder, unlocked or not, with its streams running.
struct OrganizerPreviewHost<Content: View>: View {
    @State private var model: OrganizerModel
    private let content: (OrganizerModel) -> Content

    init(
        unlocked: Bool = true,
        preset: @escaping (inout FriendFinderStatus) -> Void = { _ in },
        @ViewBuilder content: @escaping (OrganizerModel) -> Content
    ) {
        let finder = DemoFriendFinder(name: "Mihai", inGroup: true, scene: .downtown, preset: preset)
        if unlocked { _ = finder.unlockOrganizer(code: DemoFriendFinder.organizerCode) }
        _model = State(initialValue: OrganizerModel(finder: finder))
        self.content = content
    }

    var body: some View {
        content(model)
            .onAppear { model.start() }
            .onDisappear { model.stop() }
    }
}

#Preview("Nivel și anunț") {
    VStack(spacing: 16) {
        VStack(alignment: .leading) {
            ForEach(CrowdLevel.allCases, id: \.self) { CrowdLevelLine(level: $0, count: 12) }
            CrowdLevelLine(level: .quiet, count: 0)
        }
        AnnouncementCard(
            kind: .urgent,
            text: "Furtună în 20 de minute. Mergeți spre corturile de lângă intrare.",
            expiresAt: Date().addingTimeInterval(3600)
        )
    }
    .padding()
    .background(Color(.systemGroupedBackground))
}
