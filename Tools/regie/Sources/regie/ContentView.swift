import AppKit
@testable import FriendFinderKit
import RegieCore
import SwiftUI

/// The whole window: the start screen, then the status strip, the "Program" section on the
/// left and the presets, composer and sent list on the right. Sizes are large on purpose: the
/// window is shown on a projector.
struct ContentView: View {
    @ObservedObject var session: Session

    var body: some View {
        Group {
            switch session.phase {
            case .start: StartView(session: session)
            case .running: RunningView(session: session)
            }
        }
        .font(.title3)
        .onAppear {
            // Brings the window to the front with keyboard input, and names it for screenshots.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                NSApplication.shared.activate(ignoringOtherApps: true)
                if let window = NSApplication.shared.windows.first(where: { $0.isVisible }) {
                    window.makeKeyAndOrderFront(nil)
                    Session.log("window \(window.windowNumber)")
                }
            }
            if session.hasEnvironmentCode {
                Task { await session.start(typedCode: "") }
            }
        }
    }
}

// MARK: - Start

private struct StartView: View {
    @ObservedObject var session: Session
    @State private var code = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(Strings.appTitle).font(.system(size: 44, weight: .bold))
            Text(Strings.appSubtitle).foregroundStyle(.secondary)
            Text(Strings.codeLabel).font(.title2.weight(.semibold)).padding(.top, 12)
            // Never shown in clear; emptied once started.
            SecureField(Strings.codePlaceholder, text: $code)
                .textFieldStyle(.roundedBorder)
                .font(.title2)
                .frame(maxWidth: 520)
                .onSubmit(start)
            if session.hasEnvironmentCode {
                Text(Strings.codeFromEnvironment).foregroundStyle(.secondary)
            }
            Text(session.hasVerifiedKey ? Strings.keyFromEnvironment : Strings.noKeyWarning)
                .foregroundStyle(session.hasVerifiedKey ? Color.secondary : Color.orange)
                .frame(maxWidth: 720, alignment: .leading)
            HStack(spacing: 16) {
                Button(session.isStarting ? Strings.starting : Strings.startButton, action: start)
                    .controlSize(.large)
                    .buttonStyle(.borderedProminent)
                    .disabled(session.isStarting)
                    .keyboardShortcut(.defaultAction)
            }
            if let error = session.startError {
                Text(error).foregroundStyle(.red).frame(maxWidth: 720, alignment: .leading)
            }
            Spacer()
        }
        .padding(48)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func start() {
        let typed = code
        Task {
            await session.start(typedCode: typed)
            if session.phase == .running { code = "" }
        }
    }
}

// MARK: - Running

private struct RunningView: View {
    @ObservedObject var session: Session

    var body: some View {
        VStack(spacing: 0) {
            StatusStrip(session: session)
            Divider()
            HStack(alignment: .top, spacing: 0) {
                ProgrammeSection(session: session)
                    .frame(width: 600)
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        PresetsSection(session: session)
                        ComposerSection(session: session)
                        SentSection(session: session)
                    }
                    .padding(24)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .overlay(alignment: .bottomTrailing) { FakeCornerControl(session: session) }
        .sheet(isPresented: $session.isFakePanelShown) { FakePanel(session: session) }
    }
}

private struct StatusStrip: View {
    @ObservedObject var session: Session

    var body: some View {
        HStack(spacing: 32) {
            Text(Strings.appTitle).font(.title.weight(.bold))
            item(Strings.bluetoothLabel, bluetoothText, color: session.bluetooth == .ready ? .green : .orange)
            item(Strings.phonesLinked, "\(session.phonesLinked)", color: session.phonesLinked > 0 ? .green : .secondary)
            item(Strings.phonesHeard, "\(session.phonesHeard)", color: .secondary)
            Spacer()
            Text(session.isOrganizer ? Strings.organizerOn : Strings.organizerOff)
                .foregroundStyle(session.isOrganizer ? .green : .red)
            Text(session.hasVerifiedKey ? Strings.keyVerified : Strings.keyUnverified)
                .foregroundStyle(session.hasVerifiedKey ? Color.secondary : Color.orange)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 14)
        .background(.bar)
    }

    private func item(_ label: String, _ value: String, color: Color) -> some View {
        HStack(spacing: 8) {
            Circle().fill(color).frame(width: 12, height: 12)
            Text(label + ":").foregroundStyle(.secondary)
            Text(value).font(.title3.weight(.bold).monospacedDigit())
        }
    }

    private var bluetoothText: String {
        switch session.bluetooth {
        case .ready: return Strings.bluetoothReady
        case .poweredOff: return Strings.bluetoothOff
        case .unauthorized: return Strings.bluetoothUnauthorized
        case .unsupported: return Strings.bluetoothUnsupported
        case .unknown: return Strings.bluetoothUnknown
        }
    }
}

// MARK: - Programme

private struct ProgrammeSection: View {
    @ObservedObject var session: Session

    var body: some View {
        let acts = session.programme
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(Strings.programmeTitle).font(.title.weight(.bold))
                Text(Strings.programmeHint).font(.body).foregroundStyle(.secondary)
                HStack(alignment: .top, spacing: 14) {
                    ForEach(Programme.demo.byStage(acts), id: \.stage.id) { group in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(group.stage.name).font(.title3.weight(.semibold))
                            ForEach(group.acts) { act in
                                ActRow(act: act, isSelected: act.id == session.selectedActID)
                                    .onTapGesture { session.select(act) }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                    }
                }
                if let id = session.selectedActID, let act = acts.first(where: { $0.id == id }) {
                    ActEditor(session: session, act: act)
                }
            }
            .padding(24)
        }
    }
}

private struct ActRow: View {
    let act: ScheduledAct
    let isSelected: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(ProgrammeTime.range(act.start, act.end))
                .font(.body.monospacedDigit())
                .foregroundStyle(.secondary)
                .strikethrough(act.isCancelled)
            Text(act.original.name)
                .strikethrough(act.isCancelled)
            if act.isCancelled {
                Text(Strings.programmeCancelled).font(.body.weight(.semibold)).foregroundStyle(.red)
            } else {
                if act.isTimeChanged {
                    Text(Strings.programmeWasAt(ProgrammeTime.clock(act.original.start)))
                        .font(.body).foregroundStyle(.orange)
                }
                if act.isStageChanged {
                    Text(Strings.programmeMovedFrom(Programme.demo.stage(act.original.stageID)?.name ?? act.original.stageID))
                        .font(.body).foregroundStyle(.orange)
                }
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(isSelected ? Color.accentColor.opacity(0.25) : Color.secondary.opacity(0.08))
        )
        .contentShape(Rectangle())
    }
}

private struct ActEditor: View {
    @ObservedObject var session: Session
    let act: ScheduledAct

    var body: some View {
        let printed = act.original
        let otherStage = Programme.demo.stages.first { $0.id != printed.stageID }
        let result = session.selectedChange()
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(printed.name).font(.title2.weight(.bold))
                Spacer()
                Button(Strings.closeSelection) { session.selectedActID = nil }
            }
            Text(Strings.programmeNow(stage: Programme.demo.stage(act.stageID)?.name ?? act.stageID,
                                      range: act.isCancelled ? Strings.programmeCancelled : ProgrammeTime.range(act.start, act.end)))
                .font(.body)
            if act.isChanged {
                Text(Strings.programmePrinted(stage: Programme.demo.stage(printed.stageID)?.name ?? printed.stageID,
                                              range: ProgrammeTime.range(printed.start, printed.end)))
                    .font(.body).foregroundStyle(.secondary)
            }
            HStack(spacing: 12) {
                Toggle(Strings.newTime, isOn: $session.choice.changesTime)
                    .disabled(session.choice.cancelled)
                TextField(Strings.newTimePlaceholder, text: $session.timeText)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 110)
                    .disabled(!session.choice.changesTime || session.choice.cancelled)
            }
            if let otherStage {
                Toggle(Strings.otherStage(otherStage.name), isOn: $session.choice.changesStage)
                    .disabled(session.choice.cancelled)
            }
            Toggle(Strings.cancelledToggle, isOn: $session.choice.cancelled)
                .onChange(of: session.choice.cancelled) { _, isCancelled in
                    guard isCancelled else { return }
                    session.choice.changesTime = false
                    session.choice.changesStage = false
                }
            Group {
                if session.choice.cancelled {
                    Text(Strings.cancelledExcludes)
                } else if session.choice.changesTime, ProgrammeTime.festivalMinutes(typed: session.timeText) == nil {
                    Text(Strings.invalidTime).foregroundStyle(.red)
                } else if result == nil {
                    Text(Strings.nothingChanged)
                }
            }
            .font(.body)
            .foregroundStyle(.secondary)
            if let result {
                VStack(alignment: .leading, spacing: 4) {
                    MachineLine(line: result.line)
                    Text(result.humanText)
                }
            }
            Text(Strings.choicesRelativeToPrinted).font(.callout).foregroundStyle(.secondary)
            Button(Strings.useInComposer) { session.useSelectedChange() }
                .controlSize(.large)
                .buttonStyle(.borderedProminent)
                .disabled(result == nil)
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 10).stroke(Color.accentColor, lineWidth: 2))
    }
}

/// The machine line, greyed and locked.
private struct MachineLine: View {
    let line: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "lock.fill")
            Text(line).font(.title3.monospaced())
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color.secondary.opacity(0.15)))
        .help(Strings.programmeLineLabel)
    }
}

// MARK: - Presets and composer

private struct PresetsSection: View {
    @ObservedObject var session: Session

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(Strings.presetsTitle).font(.title2.weight(.bold))
            HStack(spacing: 12) {
                ForEach(OrganizerPreset.allCases) { preset in
                    Button(preset.title) {
                        if preset.text == nil {
                            session.sendResult = (true, Strings.presetScheduleHint)
                        } else {
                            session.apply(preset)
                        }
                    }
                    .controlSize(.large)
                }
            }
            Text(Strings.presetsHint).font(.body).foregroundStyle(.secondary)
        }
    }
}

private struct ComposerSection: View {
    @ObservedObject var session: Session

    var body: some View {
        let draft = session.draft
        let bytes = draft.bytes
        let limit = AnnouncementBudget.maximumBytes
        let tooLong = draft.remaining < 0
        VStack(alignment: .leading, spacing: 12) {
            Text(Strings.composerTitle).font(.title2.weight(.bold))
            HStack(spacing: 12) {
                Text(Strings.kindLabel)
                Picker(Strings.kindLabel, selection: $session.draft.kind) {
                    ForEach(AnnouncementKindValue.all, id: \.self) { kind in
                        Text(Strings.kindName(kind)).tag(kind)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .disabled(draft.programmeLine != nil)
            }
            if let line = draft.programmeLine {
                HStack(spacing: 12) {
                    MachineLine(line: line)
                    Button(Strings.removeProgrammeLine) { session.draft.removeProgrammeLine() }
                }
                Text(Strings.kindLockedHint).font(.body).foregroundStyle(.secondary)
            }
            Text(Strings.textLabel).font(.body).foregroundStyle(.secondary)
            TextEditor(text: $session.draft.humanText)
                .font(.title3)
                .frame(minHeight: 110, maxHeight: 150)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.4)))
            HStack(spacing: 16) {
                Text(Strings.byteCounter(bytes, limit))
                    .font(.title3.monospacedDigit().weight(.semibold))
                    .foregroundStyle(tooLong ? .red : .primary)
                if tooLong {
                    Text(Strings.overLimit(-draft.remaining)).foregroundStyle(.red)
                }
                Spacer()
                Text(Strings.validityLabel)
                Picker(Strings.validityLabel, selection: $session.draft.validity) {
                    ForEach(AnnouncementValidity.allCases) { validity in
                        Text(Strings.validityName(validity)).tag(validity)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 280)
            }
            Text(Strings.byteNote).font(.callout).foregroundStyle(.secondary)
            HStack(spacing: 16) {
                Button(session.isSending ? Strings.sending : Strings.sendButton) {
                    Task { await session.sendDraft() }
                }
                .controlSize(.large)
                .buttonStyle(.borderedProminent)
                .disabled(!draft.canSend || session.isSending)
                .keyboardShortcut(.return, modifiers: .command)
                if let result = session.sendResult {
                    Text(result.message).foregroundStyle(result.ok ? Color.primary : Color.red)
                }
            }
        }
    }
}

// MARK: - Sent list

private struct SentSection: View {
    @ObservedObject var session: Session

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(Strings.sentTitle).font(.title2.weight(.bold))
            if session.sent.isEmpty {
                Text(Strings.sentEmpty).foregroundStyle(.secondary)
            }
            ForEach(session.sent) { entry in
                SentRow(entry: entry, isValid: session.isValid(entry))
            }
        }
    }
}

private struct SentRow: View {
    let entry: SentEntry
    let isValid: Bool

    var body: some View {
        let announcement = entry.announcement
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 12) {
                Text(Strings.clock(announcement.issuedAt)).font(.title3.monospacedDigit().weight(.semibold))
                Text(Strings.kindName(announcement.kind.rawValue)).foregroundStyle(.secondary)
                if entry.programmeParts != nil { badge(Strings.programmeMark, .blue) }
                if entry.isFake { badge(Strings.fakeMark, .red) }
                Spacer()
                Text(isValid ? Strings.validUntil(Strings.shortClock(announcement.expiresAt)) : Strings.expired)
                    .font(.body)
                    .foregroundStyle(isValid ? Color.green : Color.secondary)
            }
            Text(entry.shownText)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(entry.isFake ? Color.red.opacity(0.08) : Color.secondary.opacity(0.08)))
    }

    private func badge(_ text: String, _ color: Color) -> some View {
        Text(text)
            .font(.body.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .background(Capsule().fill(color))
    }
}

// MARK: - Hidden fake announcement

/// A small unlabeled dot in the bottom-right corner; Control-Option-Command-F does the same.
private struct FakeCornerControl: View {
    @ObservedObject var session: Session

    var body: some View {
        Button { session.isFakePanelShown = true } label: {
            Circle().fill(Color.secondary.opacity(0.25)).frame(width: 10, height: 10)
        }
        .buttonStyle(.plain)
        .keyboardShortcut("f", modifiers: [.control, .option, .command])
        .padding(6)
    }
}

private struct FakePanel: View {
    @ObservedObject var session: Session
    @State private var text = Strings.fakeDefaultText
    @State private var result: (ok: Bool, message: String)?
    @State private var isSending = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(Strings.fakeTitle).font(.title2.weight(.bold))
            Text(Strings.fakeExplanation).frame(maxWidth: 560, alignment: .leading)
            TextField("", text: $text).textFieldStyle(.roundedBorder)
            if let result {
                Text(result.message).foregroundStyle(result.ok ? Color.primary : Color.red)
            }
            HStack {
                Button(Strings.fakeHide) { session.isFakePanelShown = false }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button(Strings.fakeSendButton) {
                    isSending = true
                    Task {
                        result = await session.sendFake(text: text)
                        isSending = false
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .disabled(isSending)
            }
        }
        .font(.title3)
        .padding(28)
        .frame(width: 640)
    }
}
