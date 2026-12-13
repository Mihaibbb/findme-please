import FriendFinderKit
import SwiftUI
import UIKit

/// The DJ screen. Before the set the DJ picks the colour, effect, duration and message (kept on
/// the phone); during the set one press on «ACUM» lights every phone together `nowLead` seconds
/// later. A drop can also be scheduled for later. Also where the organizer gives a DJ access (a
/// DJ code shown as a QR code that expires, 2 hours by default), where the DJ scans that code,
/// and where anyone sets the Drop Sync switches of their own phone (`DropSyncSettingsRows`).
///
/// Sending goes through `DropSyncCenter.send(...)`, the same call another screen (the
/// organizer's Regie) can make.
struct DropDJScreen: View {
    /// From the press to the light: time for the drop to cross the mesh (100 to 220 ms a hop
    /// in a dense crowd) and for the clock rounds to run, so that every phone, near the DJ or at
    /// the back, lights up at the same moment; also more than the 2 s a phone's clock may be
    /// moved by, so a drop is never late for it. Above `DropRules.minimumLead`.
    static let nowLead: TimeInterval = 4

    @Bindable var center: DropSyncCenter
    @Environment(\.dismiss) private var dismiss

    // Sending: what the DJ chose, kept between launches.
    @AppStorage("ff.drop.dj.color") private var colorHex = "#FF3B30"
    @AppStorage("ff.drop.dj.effect") private var effectRaw = Int(DropEffect.solid.rawValue)
    @AppStorage("ff.drop.dj.duration") private var durationSeconds = 5
    @AppStorage("ff.drop.dj.message") private var message = ""
    @State private var customColor = Color.pink
    @State private var moment = Moment.in10
    @State private var exactTime = Date().addingTimeInterval(5 * 60)
    @State private var feedback: String?
    @State private var feedbackIsError = false

    // Access
    @State private var artistName = ""
    @State private var passHours = 2
    @State private var madeCode: String?
    /// When the code just made stops working (this phone's clock).
    @State private var passUntil: Date?
    @State private var pastedCode = ""
    @State private var scanning = false
    @State private var accessFeedback: String?

    /// Pass lifetimes offered, in hours; 2 (one set) first and the default.
    static let passHourChoices = [2, 1, 4, 6]

    static let presets: [DropColor] = [
        "#FF3B30", "#FF9500", "#FFCC00", "#34C759", "#00C7BE", "#007AFF", "#AF52DE", "#FFFFFF",
    ].compactMap { DropColor(hex: $0) }

    private var color: DropColor {
        get { DropColor(hex: colorHex) ?? Self.presets[0] }
        nonmutating set { colorHex = newValue.hex }
    }

    private var effect: DropEffect {
        DropEffect(rawValue: UInt8(clamping: effectRaw)) ?? .solid
    }

    private var effectBinding: Binding<DropEffect> {
        Binding(get: { effect }, set: { effectRaw = Int($0.rawValue) })
    }

    enum Moment: Hashable, CaseIterable {
        case in10, in30, in60, exact

        var seconds: Int? {
            switch self {
            case .in10: return 10
            case .in30: return 30
            case .in60: return 60
            case .exact: return nil
            }
        }

        var title: String {
            seconds.map(DropStrings.inSeconds) ?? DropStrings.atTime
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                if !center.isAvailable {
                    Text(DropStrings.notAllowedHint)
                } else if center.canSend {
                    nowSection
                    styleSection
                    scheduledSection
                } else {
                    Section { Text(DropStrings.notAllowedHint) }
                }
                if !center.upcoming.isEmpty {
                    upcomingSection
                }
                if center.isAvailable {
                    accessSection
                }
                settingsSection
            }
            .navigationTitle(DropStrings.screenTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(DropStrings.close) { dismiss() }
                }
            }
            .sheet(isPresented: $scanning) { scanner }
            .environment(center)
        }
    }

    // MARK: Sending

    /// What the DJ chooses before the set: colour, effect, duration, message. Remembered on the phone.
    private var styleSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 12) {
                Text(DropStrings.colour).font(.subheadline.weight(.semibold))
                LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 4), spacing: 12) {
                    ForEach(Self.presets, id: \.self) { preset in
                        Button { color = preset } label: {
                            Circle()
                                .fill(preset.swiftUIColor)
                                .frame(height: 44)
                                .overlay(Circle().strokeBorder(.secondary, lineWidth: 1))
                                .overlay(
                                    Circle()
                                        .strokeBorder(BrandTheme.active.primary, lineWidth: preset == color ? 4 : 0)
                                        .padding(-5)
                                )
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(preset.hex)
                        .accessibilityAddTraits(preset == color ? .isSelected : [])
                    }
                }
                ColorPicker(DropStrings.customColour, selection: $customColor, supportsOpacity: false)
                    .onChange(of: customColor) { _, value in color = DropColor(value) }
            }
            .padding(.vertical, 4)

            Picker(DropStrings.effect, selection: effectBinding) {
                Text(DropStrings.effectSolid).tag(DropEffect.solid)
                Text(DropStrings.effectFade).tag(DropEffect.slowFade)
            }
            .pickerStyle(.segmented)

            Stepper(value: $durationSeconds, in: 1...30) {
                LabeledContent(DropStrings.duration, value: DropStrings.seconds(durationSeconds))
            }

            VStack(alignment: .leading) {
                TextField(DropStrings.messagePlaceholder, text: $message)
                    .onChange(of: message) { _, value in message = Self.limited(value) }
                Text(DropStrings.messageBytes(message.utf8.count))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text(DropStrings.styleSection)
        } footer: {
            if center.isOrganizer { Text(DropStrings.organizerCanDrop) }
        }
    }

    /// The live button: one press, every phone lights up together `nowLead` seconds later.
    private var nowSection: some View {
        Section {
            VStack(spacing: 12) {
                Button(action: sendNow) {
                    Text(isBusy ? DropStrings.nowBusy : DropStrings.nowButton)
                        .font(.system(size: isBusy ? 28 : 44, weight: .heavy, design: .rounded))
                        .foregroundStyle(color.isLight ? Color.black : Color.white)
                        .frame(width: 200, height: 200)
                        .background(Circle().fill(color.swiftUIColor))
                        .overlay(Circle().strokeBorder(.secondary.opacity(0.4), lineWidth: 1))
                        .opacity(isBusy ? 0.5 : 1)
                }
                .buttonStyle(.plain)
                .disabled(isBusy)
                .accessibilityLabel(DropStrings.nowButton)
                .accessibilityHint(DropStrings.nowHint)
                Text(DropStrings.nowHint)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)

            if let feedback, feedbackIsError {
                Text(feedback).font(.footnote).foregroundStyle(.red)
            }
        } header: {
            Text(DropStrings.nowSection)
        }
    }

    /// A drop is counting down or lit on this phone: the next press would be refused anyway.
    private var isBusy: Bool {
        center.phase != .idle
    }

    /// For later in the set: at a set moment, with a notification to closed apps.
    private var scheduledSection: some View {
        Section {
            Picker(DropStrings.moment, selection: $moment) {
                ForEach(Moment.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            if moment == .exact {
                DatePicker(
                    DropStrings.atTime,
                    selection: $exactTime,
                    in: Date()...Date().addingTimeInterval(DropRules.maximumLead),
                    displayedComponents: .hourAndMinute
                )
                Text(DropStrings.atTimeHint).font(.footnote).foregroundStyle(.secondary)
            }

            Button(action: sendScheduled) {
                Text(DropStrings.scheduleButton)
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.ffProminent)

            if let feedback {
                Text(feedback)
                    .font(.footnote)
                    .foregroundStyle(feedbackIsError ? Color.red : Color.secondary)
            }
        } header: {
            Text(DropStrings.scheduledSection)
        }
    }

    private func sendNow() {
        UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
        send(fireAt: Date().addingTimeInterval(Self.nowLead))
    }

    private func sendScheduled() {
        if let seconds = moment.seconds {
            send(fireAt: Date().addingTimeInterval(TimeInterval(seconds)))
        } else {
            // The start of the chosen minute: a round time everyone can read.
            send(fireAt: Date(timeIntervalSince1970: (exactTime.timeIntervalSince1970 / 60).rounded(.down) * 60))
        }
    }

    private func send(fireAt: Date) {
        switch center.send(
            fireAt: fireAt,
            duration: TimeInterval(durationSeconds),
            color: color,
            effect: effect,
            message: message
        ) {
        case .success(let drop):
            feedback = DropStrings.sent(Self.time(drop.fireAt))
            feedbackIsError = false
        case .failure(let error):
            feedback = DropStrings.error(error)
            feedbackIsError = true
        }
    }

    private var upcomingSection: some View {
        Section(DropStrings.upcomingSection) {
            ForEach(center.upcoming) { drop in
                HStack {
                    Circle().fill(drop.color.swiftUIColor).frame(width: 18, height: 18)
                    VStack(alignment: .leading) {
                        Text(DropStrings.upcomingRow(Self.time(drop.fireAt), Int(drop.duration)))
                        Text(DropStrings.countdownFrom(drop.signer))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    // MARK: Access

    @ViewBuilder
    private var accessSection: some View {
        if center.isOrganizer {
            Section {
                TextField(DropStrings.artistName, text: $artistName)
                Picker(DropStrings.validity, selection: $passHours) {
                    ForEach(Self.passHourChoices, id: \.self) { Text(DropStrings.hours($0)).tag($0) }
                }
                Button {
                    switch center.makePass(artistName: artistName, hours: passHours) {
                    case .success(let code):
                        madeCode = code
                        passUntil = Date().addingTimeInterval(TimeInterval(passHours) * 3600)
                        accessFeedback = nil
                    case .failure(let error):
                        madeCode = nil
                        passUntil = nil
                        accessFeedback = DropStrings.error(error)
                    }
                } label: {
                    Text(DropStrings.makeCode).frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.ffProminent)
                if let madeCode {
                    QRCodeView(text: madeCode)
                        .frame(width: 240, height: 240)
                        .frame(maxWidth: .infinity)
                    Text(DropStrings.codeHint).font(.footnote).foregroundStyle(.secondary)
                    if let passUntil {
                        Text(DropStrings.codeExpires(Self.time(passUntil)))
                            .font(.subheadline.weight(.semibold))
                    }
                    ShareLink(item: madeCode)
                }
                if let accessFeedback {
                    Text(accessFeedback).font(.footnote).foregroundStyle(.red)
                }
            } header: {
                Text(DropStrings.giveAccessTitle)
            }
        } else {
            Section(DropStrings.accessSection) {
                if center.access.hasValidPass(at: Date()), let until = center.access.passValidUntil {
                    Text(DropStrings.accessGranted(center.access.artistName ?? "", until: Self.time(until)))
                    Button(DropStrings.dropAccess, role: .destructive) { center.lockAccess() }
                } else {
                    Button { scanning = true } label: {
                        Text(DropStrings.scanCode).frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.ffProminent)
                    TextField(DropStrings.pasteCode, text: $pastedCode)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button { unlock(pastedCode) } label: {
                        Text(DropStrings.unlock).frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.ffGlass)
                    .disabled(pastedCode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    if let accessFeedback {
                        Text(accessFeedback).font(.footnote).foregroundStyle(.red)
                    }
                }
            }
        }
    }

    private func unlock(_ code: String) {
        if center.unlock(code: code) {
            pastedCode = ""
            accessFeedback = nil
        } else {
            accessFeedback = DropStrings.unlockFailed
        }
    }

    private var scanner: some View {
        NavigationStack {
            QRScannerView(
                onCode: { code in
                    scanning = false
                    unlock(code)
                },
                onUnavailable: {
                    scanning = false
                    accessFeedback = DropStrings.cameraUnavailable
                }
            )
            .ignoresSafeArea()
            .navigationTitle(DropStrings.scanTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(DropStrings.close) { scanning = false }
                }
            }
            .safeAreaInset(edge: .bottom) {
                Text(DropStrings.scanHint)
                    .padding()
                    .frame(maxWidth: .infinity)
                    .background(.regularMaterial)
            }
        }
    }

    // MARK: Settings

    private var settingsSection: some View {
        Section {
            DropSyncSettingsRows()
            if center.isAvailable {
                LabeledContent(DropStrings.clockTitle, value: DropStrings.clockValue(center.clockSync))
            }
        } header: {
            Text(DropStrings.settingsSection)
        } footer: {
            Text(DropStrings.settingsFooter)
        }
    }

    // MARK: Helpers

    /// The longest prefix whose UTF-8 fits the message limit, cut between characters.
    static func limited(_ text: String) -> String {
        guard text.utf8.count > DropRules.maxMessageBytes else { return text }
        var used = 0
        var end = text.startIndex
        for index in text.indices {
            let size = text[index].utf8.count
            if used + size > DropRules.maxMessageBytes { break }
            used += size
            end = text.index(after: index)
        }
        return String(text[..<end])
    }

    static func time(_ date: Date) -> String {
        date.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).second(.twoDigits))
    }
}

#Preview("DJ") {
    DropDJScreen(center: DropSyncCenter(finder: DemoFriendFinder(name: "Mihai", inGroup: true)))
}
