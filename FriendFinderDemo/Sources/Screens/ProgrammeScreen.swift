import FriendFinderKit
import SwiftUI

/// The festival programme by stage and time. It updates by itself: it is the built-in programme
/// with the programme changes in the announcements valid now (see `Programme.swift`), derived
/// again whenever the list changes and every 30 s, so an expired change goes by itself.
struct ProgrammeScreen: View {
    let center: AnnouncementCenter
    var programme: Programme = .demo
    let onDone: () -> Void

    var body: some View {
        NavigationStack {
            TimelineView(.periodic(from: .now, by: 30)) { timeline in
                let scheduled = programme.applying(center.list, at: timeline.date)
                ScrollViewReader { proxy in
                List {
                    Section {
                        Label {
                            Text(Strings.programmeIntro)
                        } icon: {
                            Image(systemName: "antenna.radiowaves.left.and.right")
                        }
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    }
                    ForEach(programme.byStage(scheduled), id: \.stage.id) { group in
                        Section(group.stage.name) {
                            ForEach(group.acts) { act in
                                ProgrammeActRow(act: act, programme: programme)
                            }
                        }
                        .id(group.stage.id)
                    }
                }
                .listStyle(.insetGrouped)
                #if DEBUG
                .task {
                    // DEBUG only, for screenshots: `-FFDemoProgrammeScroll s2` scrolls to that stage.
                    guard let stage = UserDefaults.standard.string(forKey: "FFDemoProgrammeScroll") else { return }
                    try? await Task.sleep(for: .seconds(3))
                    proxy.scrollTo(stage, anchor: .top)
                }
                #endif
                }
            }
            .navigationTitle(Strings.programmeTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(Strings.done, action: onDone)
                }
            }
        }
    }
}

/// One act: its time, its name and, when the organizer changed it, what changed and when.
/// Nothing is cut short at any text size: every line wraps.
struct ProgrammeActRow: View {
    let act: ScheduledAct
    let programme: Programme

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            timeLine
            Text(act.original.name)
                .font(.headline)
                .strikethrough(act.isCancelled)
                .foregroundStyle(act.isCancelled ? .secondary : .primary)
                .fixedSize(horizontal: false, vertical: true)
            if act.isStageChanged, let from = programme.stage(act.original.stageID) {
                Label(Strings.programmeMovedFrom(from.name), systemImage: "arrow.turn.down.right")
                    .font(.subheadline)
                    .foregroundStyle(.orange)
            }
            if let updatedAt = act.updatedAt {
                Label(Strings.programmeUpdatedAt(updatedAt), systemImage: AnnouncementStyle.symbol(.scheduleChange))
                    .font(.footnote)
                    .foregroundStyle(AnnouncementStyle.color(.scheduleChange))
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    /// "21:15–22:30", or the new time in bold with the old start struck through, or "Anulat".
    /// One `Text`, so it wraps at any text size instead of being cut.
    private var timeLine: Text {
        let range = ProgrammeTime.range(act.start, act.end)
        if act.isCancelled {
            let cancelled = Text(verbatim: Strings.programmeCancelled).bold().foregroundStyle(.red)
            let old = Text(verbatim: ProgrammeTime.range(act.original.start, act.original.end))
                .monospacedDigit().strikethrough().foregroundStyle(.secondary)
            return Text("\(cancelled)  \(old)")
        }
        if act.isTimeChanged {
            let new = Text(verbatim: range)
                .font(.title3).bold().monospacedDigit()
                .foregroundStyle(AnnouncementStyle.color(.scheduleChange))
            let old = Text(verbatim: ProgrammeTime.clock(act.original.start))
                .monospacedDigit().strikethrough().foregroundStyle(.secondary)
            return Text("\(new)  \(old)")
        }
        return Text(verbatim: range).fontWeight(.semibold).monospacedDigit()
    }

    private var accessibilityText: String {
        var parts: [String] = []
        if act.isCancelled {
            parts.append("\(act.original.name), \(Strings.programmeCancelled)")
        } else {
            parts.append("\(ProgrammeTime.range(act.start, act.end)), \(act.original.name)")
            if act.isTimeChanged { parts.append(Strings.programmeWasAt(ProgrammeTime.clock(act.original.start))) }
        }
        if act.isStageChanged, let from = programme.stage(act.original.stageID) {
            parts.append(Strings.programmeMovedFrom(from.name))
        }
        if let updatedAt = act.updatedAt { parts.append(Strings.programmeUpdatedAt(updatedAt)) }
        return parts.joined(separator: ". ")
    }
}

private struct ProgrammePreview: View {
    @State private var model = AppModel(finder: DemoFriendFinder(name: "Mihai", inGroup: true))

    var body: some View {
        ProgrammeScreen(center: model.announcements, onDone: {})
    }
}

#Preview("Program") {
    ProgrammePreview()
}
