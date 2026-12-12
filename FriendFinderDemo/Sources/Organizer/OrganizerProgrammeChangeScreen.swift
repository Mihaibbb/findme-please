import SwiftUI

/// What the programme change screen opens with: no act, or an act with choices already made
/// (DEBUG screenshots).
struct OrganizerProgrammeChoice: Identifiable, Equatable {
    var actID: String?
    /// The new start, in festival minutes; `nil` keeps the time.
    var time: Int?
    var otherStage = false
    var cancelled = false

    let id = UUID()
}

/// Writes a programme change: the organizer picks an act of `Programme.demo`, then a new time,
/// the other stage or "Anulat". "Pune în anunț" hands the machine line and the human text to
/// the composer, which sends them as a `scheduleChange` announcement on the usual path.
struct OrganizerProgrammeChangeScreen: View {
    let initial: OrganizerProgrammeChoice
    let onUse: (_ machineLine: String, _ humanText: String) -> Void

    @State private var path: [String] = []
    @Environment(\.dismiss) private var dismiss
    private let programme = Programme.demo

    var body: some View {
        NavigationStack(path: $path) {
            Form {
                ForEach(programme.stages) { stage in
                    Section(stage.name) {
                        ForEach(acts(on: stage)) { act in
                            NavigationLink(value: act.id) {
                                OrganizerActRow(act: act)
                            }
                        }
                    }
                }
            }
            .navigationTitle(OrganizerStrings.programmeChangeTitle)
            .navigationBarTitleDisplayMode(.inline)
            .safeAreaInset(edge: .top, spacing: 0) {
                Text(OrganizerStrings.programmeChooseAct)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal)
                    .padding(.vertical, 8)
                    .background(.bar)
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(OrganizerStrings.cancel) { dismiss() }
                }
            }
            .navigationDestination(for: String.self) { actID in
                if let act = programme.act(actID) {
                    OrganizerProgrammeActScreen(
                        act: act,
                        initial: actID == initial.actID ? initial : OrganizerProgrammeChoice(actID: actID)
                    ) { line, humanText in
                        onUse(line, humanText)
                        dismiss()
                    }
                }
            }
            .onAppear {
                if let actID = initial.actID, path.isEmpty { path = [actID] }
            }
        }
    }

    private func acts(on stage: ProgrammeStage) -> [ProgrammeAct] {
        programme.acts
            .filter { $0.stageID == stage.id }
            .sorted { ($0.start, $0.id) < ($1.start, $1.id) }
    }
}

/// "21:15–22:30  Corina Val"; the time above the name at accessibility text sizes.
private struct OrganizerActRow: View {
    let act: ProgrammeAct
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
        layout {
            Text(ProgrammeTime.range(act.start, act.end))
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)
            Text(act.name)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}

/// One act: new time, other stage or cancelled, and the result as it goes into the announcement.
private struct OrganizerProgrammeActScreen: View {
    let act: ProgrammeAct
    let onUse: (_ machineLine: String, _ humanText: String) -> Void

    @State private var changesTime: Bool
    @State private var time: Date
    @State private var changesStage: Bool
    @State private var cancelled: Bool
    private let programme = Programme.demo
    private static let romanian = Locale(identifier: "ro_RO")

    init(act: ProgrammeAct, initial: OrganizerProgrammeChoice, onUse: @escaping (String, String) -> Void) {
        self.act = act
        self.onUse = onUse
        let cancelled = initial.cancelled
        _cancelled = State(initialValue: cancelled)
        _changesTime = State(initialValue: !cancelled && initial.time != nil)
        _changesStage = State(initialValue: !cancelled && initial.otherStage)
        // A time other than the current one, so turning "Ora nouă" on is already a change.
        _time = State(initialValue: Self.date(festivalMinutes: initial.time ?? act.start + 30))
    }

    private var otherStage: ProgrammeStage? {
        programme.stages.first { $0.id != act.stageID }
    }

    private var currentStageName: String {
        programme.stage(act.stageID)?.name ?? act.stageID
    }

    private var change: ProgrammeChange {
        if cancelled { return ProgrammeChange(actID: act.id, start: .cancelled, stageID: nil) }
        let minutes = Self.festivalMinutes(time)
        let start: ProgrammeChange.Start = changesTime && minutes != act.start ? .at(minutes) : .unchanged
        return ProgrammeChange(actID: act.id, start: start, stageID: changesStage ? otherStage?.id : nil)
    }

    private var machineLine: String? { OrganizerProgrammeEncoder.machineLine(change) }
    private var humanText: String? { OrganizerProgrammeEncoder.humanText(change) }

    var body: some View {
        Form {
            Section {
                Text(OrganizerStrings.programmeNow(stage: currentStageName, range: ProgrammeTime.range(act.start, act.end)))
                    .foregroundStyle(.secondary)
            } header: {
                Text(act.name)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.primary)
                    .textCase(nil)
            }

            Section {
                Toggle(OrganizerStrings.programmeNewTime, isOn: $changesTime)
                    .disabled(cancelled)
                if changesTime && !cancelled {
                    DatePicker(OrganizerStrings.programmeNewTimeLabel, selection: $time, displayedComponents: .hourAndMinute)
                        .datePickerStyle(.wheel)
                        .labelsHidden()
                        .frame(maxWidth: .infinity)
                        .environment(\.locale, Self.romanian)
                        .accessibilityLabel(OrganizerStrings.programmeNewTimeLabel)
                }
                if let otherStage {
                    Toggle(OrganizerStrings.programmeOtherStage(otherStage.name), isOn: $changesStage)
                        .disabled(cancelled)
                }
                Toggle(OrganizerStrings.programmeCancelledToggle, isOn: $cancelled)
                    .tint(.red)
                    .onChange(of: cancelled) { _, isCancelled in
                        guard isCancelled else { return }
                        changesTime = false
                        changesStage = false
                    }
            } header: {
                Text(OrganizerStrings.programmeChangeSection)
            } footer: {
                if cancelled {
                    Text(OrganizerStrings.programmeCancelledExcludes)
                } else if machineLine == nil {
                    Text(OrganizerStrings.programmeNothingChanged)
                }
            }

            if let machineLine, let humanText {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        OrganizerMachineLineView(line: machineLine)
                        Text(humanText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.vertical, 4)
                } header: {
                    Text(OrganizerStrings.programmeResultSection)
                } footer: {
                    Text(OrganizerStrings.programmeResultFooter)
                }
            }

            Section {
                Button {
                    guard let machineLine, let humanText else { return }
                    onUse(machineLine, humanText)
                } label: {
                    Label(OrganizerStrings.programmeUse, systemImage: "square.and.pencil")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                }
                .disabled(machineLine == nil)
            }
        }
        .navigationTitle(act.name)
        .navigationBarTitleDisplayMode(.inline)
    }

    // MARK: Time

    private static func date(festivalMinutes minutes: Int) -> Date {
        let clock = ((minutes % ProgrammeTime.day) + ProgrammeTime.day) % ProgrammeTime.day
        return Calendar.current.date(bySettingHour: clock / 60, minute: clock % 60, second: 0, of: Date()) ?? Date()
    }

    private static func festivalMinutes(_ date: Date) -> Int {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
        return OrganizerProgrammeEncoder.festivalMinutes(hour: parts.hour ?? 0, minute: parts.minute ?? 0)
    }
}

#Preview("Schimbare de program") {
    OrganizerProgrammeChangeScreen(initial: OrganizerProgrammeChoice(actID: "a03", time: 23 * 60 + 30)) { _, _ in }
}
