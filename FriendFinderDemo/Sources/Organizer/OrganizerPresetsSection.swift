import FriendFinderKit
import SwiftUI

/// The ready-made announcement buttons at the top of the composer. "Schimbare de program"
/// opens the programme change screen; the others fill the composer with a template whose blanks
/// must be filled in. None sends, and a button that would replace a text the organizer already
/// wrote asks first.
struct OrganizerPresetsSection: View {
    @Bindable var model: OrganizerModel
    @State private var programmeSheet: OrganizerProgrammeChoice?
    /// The button touched while a draft was there to lose; it waits for the answer.
    @State private var asking: OrganizerPreset?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Section {
            buttons
        } header: {
            Text(OrganizerStrings.presetsSection)
        } footer: {
            Text(OrganizerStrings.presetsFooter)
        }
    }

    /// One row: the sheet, the question and the DEBUG task hang on it, not on the section.
    private var buttons: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(spacing: 10) {
                    ForEach(OrganizerPreset.allCases) { button($0) }
                    offerButton
                    sponsorButton
                }
            } else {
                Grid(horizontalSpacing: 10, verticalSpacing: 10) {
                    GridRow {
                        button(.scheduleChange)
                        button(.weather)
                    }
                    GridRow {
                        button(.lostChild)
                        button(.information)
                    }
                    GridRow {
                        offerButton
                        sponsorButton
                    }
                }
            }
        }
        .sheet(item: $programmeSheet) { choice in
            OrganizerProgrammeChangeScreen(model: model, initial: choice) { line, humanText in
                model.useProgrammeChange(machineLine: line, humanText: humanText)
            }
        }
        .confirmationDialog(
            OrganizerStrings.replaceDraftTitle,
            isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } }),
            titleVisibility: .visible,
            presenting: asking
        ) { preset in
            Button(OrganizerStrings.replaceDraftConfirm, role: .destructive) { run(preset) }
            Button(OrganizerStrings.replaceDraftKeep, role: .cancel) {}
        } message: { _ in
            Text(OrganizerStrings.replaceDraftMessage)
        }
        #if DEBUG
        .task {
            guard model.finder is DemoFriendFinder,
                  let launch = OrganizerProgrammeDebugLaunch.takeOnce() else { return }
            if let preset = launch.preset, preset != .scheduleChange { model.apply(preset) }
            if let line = launch.line, let change = ProgrammeChange.parse(line: line),
               let act = Programme.demo.act(change.actID),
               let human = OrganizerProgrammeEncoder.humanText(
                   for: ProgrammeTarget(applying: change, to: act),
                   current: ScheduledAct.builtIn(act)
               ) {
                model.useProgrammeChange(machineLine: line, humanText: human)
            }
            if launch.confirm, model.canSend { model.confirmsSend = true }
            if launch.preset == .scheduleChange || launch.choice != nil {
                // After the demo's first screen has given way to the map, which would take
                // a sheet presented earlier down with it.
                try? await Task.sleep(for: .seconds(2.5))
                programmeSheet = launch.choice ?? OrganizerProgrammeChoice()
            }
        }
        #endif
    }

    /// "Ofertă": opens the offer form in place of the text, with nothing lost: the text already
    /// written stays under it and comes back when the person leaves the offer.
    private var offerButton: some View {
        Button { model.openOffer() } label: {
            Label {
                Text(OrganizerOfferStrings.presetOffer)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "tag.fill")
                    .foregroundStyle(BrandTheme.active.accent)
            }
            .font(.subheadline.weight(.semibold))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .padding(.vertical, 4)
        }
        .buttonStyle(.ffGlass)
        .accessibilityHint(OrganizerOfferStrings.presetOfferHint)
    }

    /// "Ofertă sponsor": the offer form, prefilled with a partner's advert for the food court.
    private var sponsorButton: some View {
        Button { model.openSponsorOffer() } label: {
            Label {
                Text(OrganizerOfferStrings.presetSponsor)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "megaphone.fill")
                    .foregroundStyle(BrandTheme.active.accent)
            }
            .font(.subheadline.weight(.semibold))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .padding(.vertical, 4)
        }
        .buttonStyle(.ffGlass)
        .accessibilityHint(OrganizerOfferStrings.presetSponsorHint)
    }

    private func tap(_ preset: OrganizerPreset) {
        if model.hasDraftToLose { asking = preset } else { run(preset) }
    }

    private func run(_ preset: OrganizerPreset) {
        if preset == .scheduleChange {
            programmeSheet = OrganizerProgrammeChoice()
        } else {
            model.apply(preset)
        }
    }

    private func button(_ preset: OrganizerPreset) -> some View {
        Button { tap(preset) } label: {
            Label {
                Text(preset.title)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: preset.kind.symbolName)
                    .foregroundStyle(preset.kind.color)
            }
            .font(.subheadline.weight(.semibold))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .padding(.vertical, 4)
        }
        .buttonStyle(.ffGlass)
        .accessibilityHint(preset == .scheduleChange
            ? OrganizerStrings.presetScheduleChangeHint
            : OrganizerStrings.presetHint(preset.title))
    }
}

/// The machine line of a programme change, greyed and read-only.
struct OrganizerMachineLineView: View {
    let line: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Label(OrganizerStrings.machineLineLabel, systemImage: "lock.fill")
                .font(.caption)
            Text(line)
                .font(.callout.monospaced())
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(OrganizerStrings.machineLineAccessibility(line))
    }
}

/// Under the kind picker while the draft is a programme change: why the kind is fixed, and a
/// way back to an ordinary announcement.
struct OrganizerProgrammeLineControls: View {
    let model: OrganizerModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(OrganizerStrings.kindLockedNote)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button(OrganizerStrings.removeProgrammeChange, role: .destructive) {
                model.removeProgrammeLine()
            }
            .buttonStyle(.borderless)
        }
    }
}

#Preview("Gata făcute") {
    OrganizerPreviewHost { model in
        Form { OrganizerPresetsSection(model: model) }
    }
}
