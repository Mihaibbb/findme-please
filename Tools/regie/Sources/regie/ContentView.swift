import AppKit
@testable import FriendFinderKit
import RegieCore
import SwiftUI

/// The whole window: the start screen, then the status strip, the "Program" section on the
/// left and the presets, composer and sent list on the right. Sizes are large on purpose: the
/// window is shown on a projector. The look (mesh background, glass cards, buttons) is in
/// RegieStyle.swift.
struct ContentView: View {
    @ObservedObject var session: Session

    var body: some View {
        ZStack {
            MeshBackground()
            Group {
                switch session.phase {
                case .start: StartView(session: session)
                case .running: RunningView(session: session)
                }
            }
            .transition(.opacity)
        }
        .animation(.easeInOut(duration: 0.4), value: session.phase == .running)
        .font(.title3)
        .foregroundStyle(.white)
        .tint(Brand.accent)
        .preferredColorScheme(.dark)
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

/// Small labels that belong to the look only (section eyebrows).
private enum Eyebrow {
    static let programme = "Live · scene"
    static let presets = "Rapid"
    static let composer = "Compune"
    static let sent = "Istoric"
    static let start = "Panou organizator"
}

// MARK: - Start

private struct StartView: View {
    @ObservedObject var session: Session
    @State private var code = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Wordmark(markSize: 64, titleSize: 34)
                .padding(.bottom, 8)
            SectionHeading(eyebrow: Eyebrow.start, title: Strings.appTitle)
            Text(Strings.appSubtitle).foregroundStyle(Brand.textDim)
            Text(Strings.codeLabel).font(.title3.weight(.semibold)).padding(.top, 10)
            // Never shown in clear; emptied once started.
            SecureField(Strings.codePlaceholder, text: $code)
                .textFieldStyle(.plain)
                .font(.title2)
                .glassField()
                .onSubmit(start)
            if session.hasEnvironmentCode {
                Text(Strings.codeFromEnvironment).font(.body).foregroundStyle(Brand.textDim)
            }
            Text(session.hasVerifiedKey ? Strings.keyFromEnvironment : Strings.noKeyWarning)
                .font(.body)
                .foregroundStyle(session.hasVerifiedKey ? Brand.textDim : Brand.warning)
                .fixedSize(horizontal: false, vertical: true)
            Button(session.isStarting ? Strings.starting : Strings.startButton, action: start)
                .buttonStyle(GlowButtonStyle())
                .disabled(session.isStarting)
                .keyboardShortcut(.defaultAction)
                .padding(.top, 6)
            if let error = session.startError {
                Text(error)
                    .font(.body)
                    .foregroundStyle(Brand.danger)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(width: 620, alignment: .leading)
        .glassCard(padding: 40, cornerRadius: 32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func start() {
        let typed = code
        Task {
            await session.start(typedCode: typed)
            // Cleared after every attempt, right or wrong: the field never keeps the code.
            code = ""
        }
    }
}

// MARK: - Running

private struct RunningView: View {
    @ObservedObject var session: Session

    var body: some View {
        VStack(spacing: 18) {
            StatusStrip(session: session)
            HStack(alignment: .top, spacing: 20) {
                ProgrammeSection(session: session)
                    .frame(width: 600)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .liquidGlass(cornerRadius: 28)
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        PresetsSection(session: session)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .glassCard()
                        ComposerSection(session: session)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .glassCard()
                        SentSection(session: session)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .glassCard()
                    }
                    .padding(.bottom, 8)
                }
                .scrollIndicators(.never)
            }
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 20)
        .padding(.top, 38)
        .overlay(alignment: .bottomTrailing) { FakeCornerControl(session: session) }
        .sheet(isPresented: $session.isFakePanelShown) { FakePanel(session: session) }
    }
}

private struct StatusStrip: View {
    @ObservedObject var session: Session

    var body: some View {
        HStack(spacing: 14) {
            Wordmark()
                .padding(.trailing, 14)
            StatusPill(label: Strings.bluetoothLabel, value: bluetoothText,
                       color: session.bluetooth == .ready ? Brand.live : Brand.warning,
                       isLive: session.bluetooth == .ready)
            StatusPill(label: Strings.phonesLinked, value: "\(session.phonesLinked)",
                       color: session.phonesLinked > 0 ? Brand.live : Brand.textFaint,
                       isLive: session.phonesLinked > 0)
            StatusPill(label: Strings.phonesHeard, value: "\(session.phonesHeard)",
                       color: session.phonesHeard > 0 ? Brand.accentSoft : Brand.textFaint)
            Spacer(minLength: 12)
            RegieTag(session.isOrganizer ? Strings.organizerOn : Strings.organizerOff,
                     color: session.isOrganizer ? Brand.live : Brand.danger)
            RegieTag(session.hasVerifiedKey ? Strings.keyVerified : Strings.keyUnverified,
                     color: session.hasVerifiedKey ? Brand.accentSoft : Brand.warning)
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 14)
        .liquidGlass(cornerRadius: 28)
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
            VStack(alignment: .leading, spacing: 16) {
                SectionHeading(eyebrow: Eyebrow.programme, title: Strings.programmeTitle)
                Text(Strings.programmeHint).font(.body).foregroundStyle(Brand.textDim)
                HStack(alignment: .top, spacing: 18) {
                    ForEach(Programme.demo.byStage(acts), id: \.stage.id) { group in
                        VStack(alignment: .leading, spacing: 10) {
                            Text(group.stage.name)
                                .font(.title3.weight(.bold))
                                .foregroundStyle(Brand.accentSoft)
                            // The acts of a stage hang on one line, dot by dot, like the network.
                            VStack(alignment: .leading, spacing: 10) {
                                ForEach(group.acts) { act in
                                    ActRow(act: act, isSelected: act.id == session.selectedActID)
                                        .onTapGesture {
                                            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                                                session.select(act)
                                            }
                                        }
                                }
                            }
                            .background(alignment: .leading) {
                                LinearGradient(colors: [Brand.accentSoft.opacity(0.6), Brand.accent.opacity(0.1)],
                                               startPoint: .top, endPoint: .bottom)
                                    .frame(width: 2)
                                    .padding(.leading, 6)
                                    .padding(.vertical, 24)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                    }
                }
                if let id = session.selectedActID, let act = acts.first(where: { $0.id == id }) {
                    ActEditor(session: session, act: act)
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                }
            }
            .padding(26)
        }
        .scrollIndicators(.never)
    }
}

private struct ActRow: View {
    let act: ScheduledAct
    let isSelected: Bool
    @State private var isHovered = false

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Circle()
                .fill(isSelected ? Color.white : dotColor)
                .frame(width: 14, height: 14)
                .overlay(Circle().strokeBorder(Brand.ink.opacity(0.8), lineWidth: 3))
                .shadow(color: (isSelected ? Brand.accentLight : dotColor).opacity(0.9), radius: isSelected ? 10 : 5)
            VStack(alignment: .leading, spacing: 3) {
                Text(ProgrammeTime.range(act.start, act.end))
                    .font(.body.monospacedDigit().weight(.medium))
                    .foregroundStyle(Brand.textDim)
                    .strikethrough(act.isCancelled)
                Text(act.original.name)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(act.isCancelled ? Brand.textFaint : Color.white)
                    .strikethrough(act.isCancelled)
                if act.isCancelled {
                    Text(Strings.programmeCancelled).font(.body.weight(.semibold)).foregroundStyle(Brand.danger)
                } else {
                    if act.isTimeChanged {
                        Text(Strings.programmeWasAt(ProgrammeTime.clock(act.original.start)))
                            .font(.body).foregroundStyle(Brand.warning)
                    }
                    if act.isStageChanged {
                        Text(Strings.programmeMovedFrom(Programme.demo.stage(act.original.stageID)?.name ?? act.original.stageID))
                            .font(.body).foregroundStyle(Brand.warning)
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(isSelected
                          ? AnyShapeStyle(LinearGradient(colors: [Brand.accent.opacity(0.55), Brand.accent.opacity(0.25)],
                                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                          : AnyShapeStyle(Color.white.opacity(isHovered ? 0.1 : 0.05)))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(isSelected ? Brand.accentSoft.opacity(0.9) : Color.white.opacity(isHovered ? 0.22 : 0.08),
                                  lineWidth: 1)
            )
            .shadow(color: Brand.accent.opacity(isSelected ? 0.5 : 0), radius: 14)
        }
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .animation(.easeOut(duration: 0.15), value: isHovered)
    }

    private var dotColor: Color {
        if act.isCancelled { return Brand.danger }
        if act.isTimeChanged || act.isStageChanged { return Brand.warning }
        return Brand.accentLight
    }
}

private struct ActEditor: View {
    @ObservedObject var session: Session
    let act: ScheduledAct

    var body: some View {
        let printed = act.original
        let otherStage = Programme.demo.stages.first { $0.id != printed.stageID }
        let result = session.selectedChange()
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(printed.name).font(.title2.weight(.heavy))
                Spacer()
                Button(Strings.closeSelection) {
                    withAnimation(.easeOut(duration: 0.2)) { session.selectedActID = nil }
                }
                .buttonStyle(GlassButtonStyle(isCompact: true))
            }
            Text(Strings.programmeNow(stage: Programme.demo.stage(act.stageID)?.name ?? act.stageID,
                                      range: act.isCancelled ? Strings.programmeCancelled : ProgrammeTime.range(act.start, act.end)))
                .font(.body)
            if act.isChanged {
                Text(Strings.programmePrinted(stage: Programme.demo.stage(printed.stageID)?.name ?? printed.stageID,
                                              range: ProgrammeTime.range(printed.start, printed.end)))
                    .font(.body).foregroundStyle(Brand.textDim)
            }
            HStack(spacing: 12) {
                Toggle(Strings.newTime, isOn: $session.choice.changesTime)
                    .toggleStyle(.switch)
                    .disabled(session.choice.cancelled)
                TextField(Strings.newTimePlaceholder, text: $session.timeText)
                    .textFieldStyle(.plain)
                    .font(.title3.monospacedDigit())
                    .frame(width: 90)
                    .glassField(cornerRadius: 10)
                    .disabled(!session.choice.changesTime || session.choice.cancelled)
                    .opacity(!session.choice.changesTime || session.choice.cancelled ? 0.45 : 1)
            }
            if let otherStage {
                Toggle(Strings.otherStage(otherStage.name), isOn: $session.choice.changesStage)
                    .toggleStyle(.switch)
                    .disabled(session.choice.cancelled)
            }
            Toggle(Strings.cancelledToggle, isOn: $session.choice.cancelled)
                .toggleStyle(.switch)
                .tint(Brand.danger)
                .onChange(of: session.choice.cancelled) { _, isCancelled in
                    guard isCancelled else { return }
                    session.choice.changesTime = false
                    session.choice.changesStage = false
                }
            Group {
                if session.choice.cancelled {
                    Text(Strings.cancelledExcludes).foregroundStyle(Brand.textDim)
                } else if session.choice.changesTime, ProgrammeTime.festivalMinutes(typed: session.timeText) == nil {
                    Text(Strings.invalidTime).foregroundStyle(Brand.danger)
                } else if result == nil {
                    Text(Strings.nothingChanged).foregroundStyle(Brand.textDim)
                }
            }
            .font(.body)
            if let result {
                VStack(alignment: .leading, spacing: 6) {
                    MachineLine(line: result.line)
                    Text(result.humanText)
                }
            }
            Text(Strings.choicesRelativeToPrinted).font(.callout).foregroundStyle(Brand.textFaint)
            Button(Strings.useInComposer) { session.useSelectedChange() }
                .buttonStyle(GlowButtonStyle())
                .disabled(result == nil)
        }
        .glassCard(padding: 20, cornerRadius: 20, highlighted: true)
    }
}

/// The machine line, greyed and locked.
private struct MachineLine: View {
    let line: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "lock.fill").font(.body)
            Text(line).font(.title3.monospaced())
        }
        .foregroundStyle(Brand.accentSoft)
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.black.opacity(0.35)))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
            .strokeBorder(Brand.accentSoft.opacity(0.25), style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
        .help(Strings.programmeLineLabel)
    }
}

// MARK: - Presets and composer

private struct PresetsSection: View {
    @ObservedObject var session: Session

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionHeading(eyebrow: Eyebrow.presets, title: Strings.presetsTitle)
            HStack(spacing: 10) {
                ForEach(OrganizerPreset.allCases) { preset in
                    Button {
                        if preset.text == nil {
                            session.sendResult = (true, Strings.presetScheduleHint)
                        } else {
                            session.apply(preset)
                        }
                    } label: {
                        Label(preset.title, systemImage: Self.symbol(preset))
                    }
                    .buttonStyle(GlassButtonStyle())
                }
            }
            Text(Strings.presetsHint).font(.body).foregroundStyle(Brand.textDim)
        }
    }

    private static func symbol(_ preset: OrganizerPreset) -> String {
        switch preset.kind {
        case AnnouncementKindValue.scheduleChange: return "calendar.badge.clock"
        case AnnouncementKindValue.weather: return "cloud.bolt.rain"
        case AnnouncementKindValue.urgent: return "exclamationmark.triangle"
        default: return "info.circle"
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
        VStack(alignment: .leading, spacing: 14) {
            SectionHeading(eyebrow: Eyebrow.composer, title: Strings.composerTitle)
            HStack(spacing: 14) {
                Text(Strings.kindLabel).foregroundStyle(Brand.textDim)
                GlassSegmented(options: AnnouncementKindValue.all, selection: $session.draft.kind) {
                    Strings.kindName($0)
                }
                .disabled(draft.programmeLine != nil)
            }
            if let line = draft.programmeLine {
                HStack(spacing: 12) {
                    MachineLine(line: line)
                    Button(Strings.removeProgrammeLine) { session.draft.removeProgrammeLine() }
                        .buttonStyle(GlassButtonStyle(isCompact: true))
                }
                Text(Strings.kindLockedHint).font(.body).foregroundStyle(Brand.textDim)
            }
            Text(Strings.textLabel).font(.body).foregroundStyle(Brand.textDim)
            TextEditor(text: $session.draft.humanText)
                .font(.title3)
                .scrollContentBackground(.hidden)
                .frame(minHeight: 110, maxHeight: 150)
                .glassField(cornerRadius: 16)
            HStack(spacing: 16) {
                ByteMeter(used: bytes, limit: limit, remaining: draft.remaining)
                if tooLong {
                    Text(Strings.overLimit(-draft.remaining)).font(.body).foregroundStyle(Brand.danger)
                }
                Spacer()
                Text(Strings.validityLabel).foregroundStyle(Brand.textDim)
                GlassSegmented(options: Array(AnnouncementValidity.allCases), selection: $session.draft.validity) {
                    Strings.validityName($0)
                }
                .frame(width: 300)
            }
            Text(Strings.byteNote).font(.callout).foregroundStyle(Brand.textFaint)
            HStack(spacing: 16) {
                Button {
                    Task { await session.sendDraft() }
                } label: {
                    Label(session.isSending ? Strings.sending : Strings.sendButton, systemImage: "dot.radiowaves.left.and.right")
                }
                .buttonStyle(GlowButtonStyle())
                .disabled(!draft.canSend || session.isSending)
                .keyboardShortcut(.return, modifiers: .command)
                if let result = session.sendResult {
                    Text(result.message)
                        .font(.body)
                        .foregroundStyle(result.ok ? Color.white : Brand.danger)
                }
            }
        }
    }
}

/// "12 / 304 octeți" with a thin bar that fills as the text grows and turns red past the limit.
private struct ByteMeter: View {
    let used: Int
    let limit: Int
    /// Plain letters that still fit in the codec's slices; negative when too long.
    let remaining: Int

    var body: some View {
        // The bar shows the slice budget (bytes lost at slice ends count as used).
        let slicesUsed = limit - remaining
        let tooLong = remaining < 0
        let fraction = limit > 0 ? min(max(Double(slicesUsed) / Double(limit), 0), 1) : 0
        let color = tooLong ? Brand.danger : (fraction > 0.85 ? Brand.warning : Brand.accentLight)
        VStack(alignment: .leading, spacing: 6) {
            Text(Strings.byteCounter(used, limit))
                .font(.title3.monospacedDigit().weight(.semibold))
                .foregroundStyle(tooLong ? Brand.danger : Color.white)
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.1))
                Capsule()
                    .fill(color)
                    .frame(width: 180 * fraction)
                    .shadow(color: color.opacity(0.8), radius: 6)
            }
            .frame(width: 180, height: 5)
            .animation(.easeOut(duration: 0.2), value: fraction)
        }
    }
}

// MARK: - Sent list

private struct SentSection: View {
    @ObservedObject var session: Session

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeading(eyebrow: Eyebrow.sent, title: Strings.sentTitle)
            if session.sent.isEmpty {
                Text(Strings.sentEmpty).foregroundStyle(Brand.textDim)
            }
            ForEach(session.sent) { entry in
                SentRow(entry: entry, isValid: session.isValid(entry))
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: session.sent.count)
    }
}

private struct SentRow: View {
    let entry: SentEntry
    let isValid: Bool

    var body: some View {
        let announcement = entry.announcement
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                Text(Strings.clock(announcement.issuedAt)).font(.title3.monospacedDigit().weight(.bold))
                RegieTag(Strings.kindName(announcement.kind.rawValue), color: Brand.accentSoft)
                if entry.programmeParts != nil { RegieTag(Strings.programmeMark, color: Brand.accentLight) }
                if entry.isFake { RegieTag(Strings.fakeMark, color: Brand.danger) }
                Spacer()
                HStack(spacing: 6) {
                    Circle()
                        .fill(isValid ? Brand.live : Brand.textFaint)
                        .frame(width: 8, height: 8)
                        .shadow(color: isValid ? Brand.live : .clear, radius: 4)
                    Text(isValid ? Strings.validUntil(Strings.shortClock(announcement.expiresAt)) : Strings.expired)
                        .font(.body)
                        .foregroundStyle(isValid ? Brand.live : Brand.textFaint)
                }
            }
            Text(entry.shownText).foregroundStyle(isValid ? Color.white : Brand.textDim)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(entry.isFake ? Brand.danger.opacity(0.12) : Color.white.opacity(0.05))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(entry.isFake ? Brand.danger.opacity(0.4) : Color.white.opacity(0.1), lineWidth: 1)
        )
    }
}

// MARK: - Hidden fake announcement

/// A small unlabeled dot in the bottom-right corner; Control-Option-Command-F does the same.
private struct FakeCornerControl: View {
    @ObservedObject var session: Session

    var body: some View {
        Button { session.isFakePanelShown = true } label: {
            Circle().fill(Color.white.opacity(0.12)).frame(width: 10, height: 10)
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
    /// The first press only arms the button; the second sends. Typing disarms it.
    @State private var isArmed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // A red banner, so this panel cannot be taken for the real composer.
            Text(Strings.fakeBanner)
                .font(.headline.weight(.heavy))
                .tracking(1.5)
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background(Brand.danger, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            Text(Strings.fakeTitle).font(.title2.weight(.heavy))
            Text(Strings.fakeExplanation)
                .foregroundStyle(Brand.textDim)
                .frame(maxWidth: 560, alignment: .leading)
            TextField("", text: $text)
                .textFieldStyle(.plain)
                .glassField()
                .onChange(of: text) { isArmed = false }
            Text(Strings.fakePrefix + "…").font(.body).foregroundStyle(Brand.textFaint)
            if isArmed {
                Text(Strings.fakeConfirmHint).font(.body).foregroundStyle(Brand.warning)
            }
            if let result {
                Text(result.message).foregroundStyle(result.ok ? Color.white : Brand.danger)
            }
            HStack {
                Button(Strings.fakeHide) { session.isFakePanelShown = false }
                    .buttonStyle(GlassButtonStyle(isCompact: true))
                    .keyboardShortcut(.cancelAction)
                Spacer()
                // No default action and no Return shortcut: only a deliberate click, twice.
                Button(isArmed ? Strings.fakeConfirmButton : Strings.fakeArmButton) {
                    guard isArmed else {
                        isArmed = true
                        return
                    }
                    isArmed = false
                    isSending = true
                    Task {
                        result = await session.sendFake(text: text)
                        isSending = false
                    }
                }
                .buttonStyle(GlowButtonStyle(color: Brand.danger))
                .disabled(isSending)
            }
        }
        .font(.title3)
        .foregroundStyle(.white)
        .padding(28)
        .frame(width: 640)
        .background(LinearGradient(colors: [Brand.navy, Brand.ink], startPoint: .top, endPoint: .bottom))
        .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Brand.danger, lineWidth: 4))
        .preferredColorScheme(.dark)
    }
}
