import SwiftUI

/// What the programme change screen opens with: no act, or an act with choices already made
/// (DEBUG screenshots).
struct OrganizerProgrammeChoice: Identifiable, Equatable {
    var actID: String?
    /// The new start, in festival minutes; `nil` keeps what the programme shows now.
    var time: Int?
    /// The new stage; `nil` keeps what the programme shows now.
    var stageID: String?
    var cancelled: Bool?

    let id = UUID()
}

/// Writes a programme change: the organizer picks an act of `Programme.demo`, sees how it stands
/// now (the built-in programme with the changes already in force, as the Program page shows it),
/// and edits that: a new time, another stage or "Anulat". "Pune în anunț" hands the machine line
/// and the human text to the composer, which sends them as a `scheduleChange` announcement on the
/// usual path.
///
/// The line written is for the whole result, not for the difference (see
/// `OrganizerProgrammeEncoder`), so a second change to an act keeps the first one's time or
/// stage; and the screen says when the new announcement replaces one sent before.
struct OrganizerProgrammeChangeScreen: View {
    let model: OrganizerModel
    let initial: OrganizerProgrammeChoice
    let onUse: (_ machineLine: String, _ humanText: String) -> Void

    @State private var path: [String] = []
    @Environment(\.dismiss) private var dismiss
    private let programme = Programme.demo

    /// The programme as it stands now, from the announcements in force.
    private func scheduled(_ id: String) -> ScheduledAct? {
        programme.applying(model.announcements, at: Date()).first { $0.id == id }
    }

    var body: some View {
        NavigationStack(path: $path) {
            Form {
                ForEach(programme.byStage(programme.applying(model.announcements, at: Date())), id: \.stage.id) { group in
                    Section(group.stage.name) {
                        ForEach(group.acts) { act in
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
                if let act = scheduled(actID) {
                    OrganizerProgrammeActScreen(
                        current: act,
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
}

/// "21:15–22:30  Corina Val", with "anulat" or "schimbat la 21:04" under it when the act is not
/// as built in; the time above the name at accessibility text sizes.
private struct OrganizerActRow: View {
    let act: ScheduledAct
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
        VStack(alignment: .leading, spacing: 2) {
            layout {
                Text(ProgrammeTime.range(act.start, act.end))
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .strikethrough(act.isCancelled)
                Text(act.original.name)
                    .strikethrough(act.isCancelled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let updatedAt = act.updatedAt {
                Text(act.isCancelled
                     ? OrganizerStrings.programmeRowCancelled(at: updatedAt)
                     : OrganizerStrings.programmeRowChanged(at: updatedAt))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// One act, from the state it has now: new time, another stage or cancelled, and the result as it
/// goes into the announcement.
private struct OrganizerProgrammeActScreen: View {
    let current: ScheduledAct
    let onUse: (_ machineLine: String, _ humanText: String) -> Void

    @State private var cancelled: Bool
    @State private var time: Date
    @State private var stageID: String
    private let programme = Programme.demo
    private static let romanian = Locale(identifier: "ro_RO")

    init(current: ScheduledAct, initial: OrganizerProgrammeChoice, onUse: @escaping (String, String) -> Void) {
        self.current = current
        self.onUse = onUse
        _cancelled = State(initialValue: initial.cancelled ?? current.isCancelled)
        _time = State(initialValue: Self.date(festivalMinutes: initial.time ?? current.start))
        _stageID = State(initialValue: initial.stageID ?? current.stageID)
    }

    private var act: ProgrammeAct { current.original }

    private var target: ProgrammeTarget {
        ProgrammeTarget(actID: act.id, isCancelled: cancelled, start: Self.festivalMinutes(time), stageID: stageID)
    }

    /// Both, or neither: a change with nothing to say is not offered.
    private var result: (line: String, human: String)? {
        guard let human = OrganizerProgrammeEncoder.humanText(for: target, current: current),
              let line = OrganizerProgrammeEncoder.machineLine(for: target) else { return nil }
        return (line, human)
    }

    var body: some View {
        Form {
            Section {
                Text(nowText)
                    .foregroundStyle(.secondary)
                if let updatedAt = current.updatedAt {
                    Label(OrganizerStrings.programmeReplaces(at: updatedAt), systemImage: "arrow.triangle.2.circlepath")
                        .font(.subheadline)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } header: {
                Text(act.name)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.primary)
                    .textCase(nil)
            }

            Section {
                Toggle(OrganizerStrings.programmeCancelledToggle, isOn: $cancelled)
                    .tint(.red)
                if !cancelled {
                    DatePicker(OrganizerStrings.programmeStartLabel, selection: $time, displayedComponents: .hourAndMinute)
                        .environment(\.locale, Self.romanian)
                    Picker(OrganizerStrings.programmeStageLabel, selection: $stageID) {
                        ForEach(programme.stages) { stage in
                            Text(stage.name).tag(stage.id)
                        }
                    }
                }
            } header: {
                Text(OrganizerStrings.programmeChangeSection)
            } footer: {
                if result == nil {
                    Text(OrganizerStrings.programmeNothingChanged)
                }
            }

            if let result {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        OrganizerMachineLineView(line: result.line)
                        Text(result.human)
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
                    guard let result else { return }
                    onUse(result.line, result.human)
                } label: {
                    Label(OrganizerStrings.programmeUse, systemImage: "square.and.pencil")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                }
                .disabled(result == nil)
            }
        }
        .navigationTitle(act.name)
        .navigationBarTitleDisplayMode(.inline)
    }

    /// "Acum: Nexus Hall, 21:15–22:30", or "Acum: anulat".
    private var nowText: String {
        if current.isCancelled { return OrganizerStrings.programmeNowCancelled }
        let stage = programme.stage(current.stageID)?.name ?? current.stageID
        return OrganizerStrings.programmeNow(stage: stage, range: ProgrammeTime.range(current.start, current.end))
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
    OrganizerPreviewHost { model in
        OrganizerProgrammeChangeScreen(model: model, initial: OrganizerProgrammeChoice(actID: "a03", time: 23 * 60 + 30)) { _, _ in }
    }
}
