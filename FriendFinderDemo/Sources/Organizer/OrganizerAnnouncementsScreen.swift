import FriendFinderKit
import SwiftUI

/// The announcement composer, with a preview and a confirmation before it goes to every
/// phone, and the announcements in force below it.
struct OrganizerAnnouncementsScreen: View {
    @Bindable var model: OrganizerModel
    /// DEBUG screenshots: scroll once to "send" or "inForce"; `nil` otherwise.
    var debugScroll: String?

    @FocusState private var textFocused: Bool
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private static let inForceAnchor = "inForce"
    private static let sendAnchor = "send"

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                Form {
                    OrganizerPresetsSection(model: model)
                    if model.offerDraft != nil {
                        OrganizerOfferSection(model: model)
                    } else {
                        composerSection
                    }
                    Section(label: OrganizerStrings.previewSection) {
                        Group {
                            if let offer = model.offerDraft {
                                OrganizerOfferPreview(draft: offer, places: model.places.places)
                            } else {
                                TimelineView(.periodic(from: .now, by: 60)) { context in
                                    AnnouncementCard(
                                        kind: model.draftKind,
                                        text: model.draftPreviewText,
                                        expiresAt: context.date.addingTimeInterval(TimeInterval(model.draftMinutes) * 60)
                                    )
                                }
                            }
                        }
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets())
                    }
                    sendSection
                        .id(Self.sendAnchor)
                    inForceSection
                        .id(Self.inForceAnchor)
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: model.sendResult) { _, result in
                    // The line after sending sits under the button; bring it into view.
                    guard result != nil else { return }
                    withAnimation { proxy.scrollTo(Self.sendAnchor, anchor: .center) }
                }
                .task {
                    guard let debugScroll else { return }
                    try? await Task.sleep(for: .milliseconds(300))
                    proxy.scrollTo(debugScroll, anchor: .top)
                }
            }
            .navigationTitle(OrganizerStrings.announcementsTitle.uppercased())
            .toolbar {
                OrganizerCloseButton()
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button(OrganizerStrings.close) { textFocused = false }
                }
            }
            .alert(
                model.offerDraft == nil ? OrganizerStrings.sendConfirmTitle : OrganizerOfferStrings.sendConfirmTitle,
                isPresented: $model.confirmsSend
            ) {
                Button(OrganizerStrings.cancel, role: .cancel) {}
                Button(OrganizerStrings.sendToEveryone) {
                    Task { await model.send() }
                }
            } message: {
                Text(OrganizerStrings.sendConfirmMessage(
                    text: model.draftPreviewText,
                    until: Date().addingTimeInterval(TimeInterval(model.draftMinutes) * 60)
                ))
            }
        }
    }

    // MARK: Composer

    private var composerSection: some View {
        Section {
            VStack(alignment: .trailing, spacing: 6) {
                // A programme change: its machine line is shown apart and only the human text is edited.
                let programmeLine = model.draftProgrammeLine
                if let programmeLine { OrganizerMachineLineView(line: programmeLine) }
                TextField(
                    programmeLine == nil ? OrganizerStrings.composerPlaceholder : OrganizerStrings.humanTextPlaceholder,
                    text: programmeLine == nil ? $model.draftText : $model.draftHumanText,
                    axis: .vertical
                )
                    .lineLimit(3...8)
                    .focused($textFocused)
                    .accessibilityLabel(programmeLine == nil ? OrganizerStrings.composerTextLabel : OrganizerStrings.humanTextLabel)
                    .accessibilityHint(OrganizerStrings.remaining(model.draftRemaining))
                    .onChange(of: model.draftText) { _, newValue in
                        if !newValue.isEmpty, model.sendResult != nil { model.sendResult = nil }
                        // Nothing left of the template: what is typed next is free text.
                        if newValue.isEmpty { model.draftIsFromTemplate = false }
                    }
                Text(OrganizerStrings.remaining(model.draftRemaining))
                    .font(.footnote.monospacedDigit())
                    .multilineTextAlignment(.trailing)
                    .foregroundStyle(remainingColor)
                    .accessibilityAddTraits(.updatesFrequently)
            }
            if model.draftHasBlank {
                Label(OrganizerStrings.blanksWarning, systemImage: "pencil.line")
                    .font(.footnote)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let until = model.replacedChangeOutlasting(draftAt: Date()) {
                Label(OrganizerStrings.programmeShorterThanReplaced(until: until), systemImage: "clock.badge.exclamationmark")
                    .font(.footnote)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Picker(OrganizerStrings.kindLabel, selection: $model.draftKind) {
                ForEach(AnnouncementKind.allCases, id: \.self) { kind in
                    Label(OrganizerStrings.kind(kind), systemImage: kind.symbolName)
                        .tag(kind)
                }
            }
            .disabled(model.draftProgrammeLine != nil)
            if model.draftProgrammeLine != nil { OrganizerProgrammeLineControls(model: model) }
            VStack(alignment: .leading, spacing: 8) {
                Text(OrganizerStrings.validityLabel)
                // Segments cannot grow with very large text; a menu can.
                if dynamicTypeSize.isAccessibilitySize {
                    validityPicker
                        .pickerStyle(.menu)
                } else {
                    validityPicker
                        .pickerStyle(.segmented)
                }
            }
        } header: {
            Text(OrganizerStrings.composerSection)
        } footer: {
            Text(OrganizerStrings.budgetNote)
        }
    }

    private var validityPicker: some View {
        Picker(OrganizerStrings.validityLabel, selection: $model.draftValidity) {
            ForEach(AnnouncementValidity.allCases) { validity in
                Text(OrganizerStrings.validity(minutes: validity.minutes))
                    .accessibilityLabel(OrganizerStrings.validityAccessibility(minutes: validity.minutes))
                    .tag(validity)
            }
        }
        .labelsHidden()
    }

    private var remainingColor: Color {
        if model.draftRemaining < 0 { return .red }
        if model.draftRemaining < 30 { return .orange }
        return .secondary
    }

    private var sendSection: some View {
        Section {
            if let result = model.sendResult {
                switch result {
                case .sent:
                    Label(OrganizerStrings.sent, systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                case let .failed(message):
                    Label(message, systemImage: "exclamationmark.circle")
                        .foregroundStyle(.red)
                }
            }
            Button {
                textFocused = false
                model.confirmsSend = true
            } label: {
                HStack {
                    Spacer()
                    if model.isSending {
                        ProgressView()
                        Text(OrganizerStrings.sending)
                    } else {
                        Label(OrganizerStrings.sendToEveryone, systemImage: "megaphone.fill")
                    }
                    Spacer()
                }
                .ffHeading(14, relativeTo: .headline)
                // A plain row button keeps its colours when disabled; dim it by hand.
                .foregroundStyle(model.canSend ? BrandTheme.active.accent : Color.secondary)
            }
            .disabled(!model.canSend)
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                if model.draftHasBlank {
                    Label(OrganizerStrings.blanksSendNote, systemImage: "exclamationmark.circle")
                        .foregroundStyle(.orange)
                }
                // Missing internet never blocks sending; this line only says which way it goes.
                Label(routeText, systemImage: model.announcementRoute == .bluetoothAndServer
                    ? "antenna.radiowaves.left.and.right"
                    : "dot.radiowaves.left.and.right")
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var routeText: String {
        switch model.announcementRoute {
        case .bluetoothAndServer: OrganizerStrings.routeBoth
        case .bluetoothOnlyOffline: OrganizerStrings.routeBluetoothOffline
        case .bluetoothOnlyNoServer: OrganizerStrings.routeBluetoothNoServer
        }
    }

    // MARK: In force

    private var inForceSection: some View {
        Section(label: OrganizerStrings.inForceSection) {
            if model.announcements.isEmpty {
                Text(OrganizerStrings.inForceEmpty)
                    .foregroundStyle(.secondary)
            }
            ForEach(model.announcements) { announcement in
                TimelineView(.periodic(from: .now, by: 30)) { context in
                    InForceRow(announcement: announcement, now: context.date)
                }
            }
        }
    }
}

/// An announcement in force: kind, text and the time left.
private struct InForceRow: View {
    let announcement: Announcement
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label {
                Text(OrganizerStrings.kind(announcement.kind))
                    .ffLabel(large: true)
            } icon: {
                Image(systemName: announcement.kind.symbolName)
                    .foregroundStyle(announcement.kind.color)
            }
            Text(AnnouncementText.shown(announcement))
                .fixedSize(horizontal: false, vertical: true)
            Text(OrganizerStrings.expiresIn(announcement.expiresAt.timeIntervalSince(now), at: announcement.expiresAt))
                .font(.footnote)
                .fixedSize(horizontal: false, vertical: true)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}

#Preview("Anunțuri") {
    OrganizerPreviewHost { model in
        OrganizerAnnouncementsScreen(model: model)
    }
}

#Preview("Anunțuri, fără internet") {
    OrganizerPreviewHost(preset: { $0.internetReachable = false }) { model in
        OrganizerAnnouncementsScreen(model: model)
    }
}
