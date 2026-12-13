import AppKit
import RegieCore
import SwiftUI

/// The window around the pages: a sidebar with the sections and, to its right, the page.
/// Each page is a module of the Nibiru app's FindMe SDK seen from the organizer's side.
struct RegieShell: View {
    @ObservedObject var session: Session
    @ObservedObject var store: AnalyticsStore
    @State private var section: RegieSection
    @Namespace private var selection

    init(session: Session, store: AnalyticsStore, initial: RegieSection = .live) {
        self.session = session
        self.store = store
        _section = State(initialValue: initial)
    }

    var body: some View {
        HStack(spacing: 0) {
            Sidebar(section: $section, session: session, store: store, selection: selection)
                .frame(width: 244)
            Group {
                switch section {
                case .live: LiveView(store: store)
                case .places: PlacesView(store: store)
                case .groups: GroupsView(store: store)
                case .campaigns: CampaignsView(store: store, session: session)
                case .announcements: AnnouncementsPage(session: session)
                }
            }
            .id(section)
            .transition(.opacity.combined(with: .scale(scale: 0.99)))
            .padding(.top, 34)
            .padding(.trailing, 22)
            .padding(.bottom, 20)
            .padding(.leading, 6)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .animation(.smooth(duration: 0.35), value: section)
    }
}

/// The Announcements page keeps what the Regie always did: start the link with the organizer
/// code, then presets, composer, programme and the list of what was sent.
struct AnnouncementsPage: View {
    @ObservedObject var session: Session

    var body: some View {
        Group {
            switch session.phase {
            case .start:
                // REGIE_PREVIEW=1, for screenshots only: the composer without starting Bluetooth. Nothing can be sent.
                if ProcessInfo.processInfo.environment["REGIE_PREVIEW"] == "1" {
                    RunningView(session: session)
                } else {
                    StartView(session: session)
                }
            case .running: RunningView(session: session)
            }
        }
        .transition(.opacity)
        .animation(.easeInOut(duration: 0.4), value: session.phase == .running)
    }
}

// MARK: - Sidebar

private struct Sidebar: View {
    @Binding var section: RegieSection
    @ObservedObject var session: Session
    @ObservedObject var store: AnalyticsStore
    let selection: Namespace.ID

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Wordmark(markSize: 38, titleSize: 19)
                .padding(.top, 40)
            Text(AnalyticsStrings.moduleLine)
                .font(.callout.weight(.semibold))
                .foregroundStyle(Brand.textDim)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 10)
                .padding(.bottom, 26)
            VStack(spacing: 6) {
                ForEach(RegieSection.allCases) { item in
                    SidebarItem(section: item, isSelected: item == section, namespace: selection)
                        .onTapGesture { section = item }
                }
            }
            Spacer(minLength: 12)
            DataSetPicker(store: store)
            Text(AnalyticsStrings.sidebarPrinciple)
                .font(.callout)
                .foregroundStyle(Brand.textDim)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 14)
            LinkStatus(session: session)
                .padding(.top, 14)
        }
        .padding(.horizontal, 18)
        .padding(.bottom, 20)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .background(Brand.night)
        .overlay(alignment: .trailing) { Rectangle().fill(Brand.hairline).frame(width: 1) }
    }
}

private struct SidebarItem: View {
    let section: RegieSection
    let isSelected: Bool
    let namespace: Namespace.ID
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).frame(width: 24)
            Text(section.title.uppercased()).font(RegieFont.label(15)).tracking(RegieFont.labelTracking)
            Spacer(minLength: 0)
        }
        .foregroundStyle(isSelected ? Color.white : Brand.textDim)
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background {
            if isSelected {
                // The selected row: a raised grey row, white label, and the one pink marker.
                RoundedRectangle(cornerRadius: 14)
                    .fill(Brand.raised)
                    .overlay(alignment: .leading) {
                        Capsule().fill(Brand.accent).frame(width: 4).padding(.vertical, 9).padding(.leading, 5)
                    }
                    .matchedGeometryEffect(id: "sidebar-pill", in: namespace)
            } else if isHovered {
                RoundedRectangle(cornerRadius: 14).fill(Brand.card)
            }
        }
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    private var symbol: String {
        switch section {
        case .live: return "dot.radiowaves.left.and.right"
        case .places: return "mappin.and.ellipse"
        case .groups: return "person.3.fill"
        case .campaigns: return "megaphone.fill"
        case .announcements: return "bell.badge.fill"
        }
    }
}

/// Which data set the numbers come from: the two bundled demo sets or a file chosen by hand.
private struct DataSetPicker: View {
    @ObservedObject var store: AnalyticsStore

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(AnalyticsStrings.setLabel.uppercased())
                .font(RegieFont.label(12)).tracking(RegieFont.labelTracking).foregroundStyle(Brand.textDim)
            Menu {
                ForEach(DemoFileSource.Bundled.allCases, id: \.rawValue) { bundled in
                    Button(bundled.title) { store.use(DemoFileSource(bundled: bundled)) }
                }
                Divider()
                Button(AnalyticsStrings.openFile) { openFile() }
            } label: {
                HStack {
                    Text(store.sourceName).font(.body.weight(.semibold)).lineLimit(1)
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.up.chevron.down").font(.caption)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .controlGlass(in: RoundedRectangle(cornerRadius: 12), fallbackFill: Color.white.opacity(0.06), fallbackStroke: Color.white.opacity(0.12))
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            if store.isDemo { DemoTag() }
            if let error = store.loadError {
                Text(error).font(.callout).foregroundStyle(Brand.danger).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func openFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.message = AnalyticsStrings.openFilePrompt
        guard panel.runModal() == .OK, let url = panel.url else { return }
        store.use(DemoFileSource(url: url))
    }
}

private struct LinkStatus: View {
    @ObservedObject var session: Session

    var body: some View {
        StatusPill(label: "Bluetooth", value: session.phase == .running ? AnalyticsStrings.linkRunning.replacingOccurrences(of: "Legătură ", with: "") : AnalyticsStrings.linkIdle.replacingOccurrences(of: "Legătură ", with: ""),
                   color: session.phase == .running ? Brand.live : Brand.textFaint, isLive: session.phase == .running)
    }
}
