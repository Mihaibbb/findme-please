import FriendFinderKit
import SwiftUI
import UIKit

/// The DJ screen: pick a colour, a moment and an effect, press «Drop». Also where the organizer
/// gives a DJ access (a DJ code shown as a QR code), where the DJ scans that code, and where
/// anyone turns the light effects and the torch off on their own phone.
///
/// Sending goes through `DropSyncCenter.send(...)`, the same call another screen (the
/// organizer's Regie) can make.
struct DropDJScreen: View {
    @Bindable var center: DropSyncCenter
    @Environment(\.dismiss) private var dismiss

    // Sending
    @State private var color = DropDJScreen.presets[0]
    @State private var customColor = Color.pink
    @State private var effect = DropEffect.solid
    @State private var durationSeconds = 5
    @State private var moment = Moment.in10
    @State private var exactTime = Date().addingTimeInterval(5 * 60)
    @State private var message = ""
    @State private var feedback: String?
    @State private var feedbackIsError = false

    // Access
    @State private var artistName = ""
    @State private var passHours = 6
    @State private var madeCode: String?
    @State private var pastedCode = ""
    @State private var scanning = false
    @State private var accessFeedback: String?

    @State private var showsWarning = false

    static let presets: [DropColor] = [
        "#FF3B30", "#FF9500", "#FFCC00", "#34C759", "#00C7BE", "#007AFF", "#AF52DE", "#FFFFFF",
    ].compactMap { DropColor(hex: $0) }

    enum Moment: Hashable, CaseIterable {
        case in5, in10, in30, in60, exact

        var seconds: Int? {
            switch self {
            case .in5: return 5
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
                    sendSection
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
            .alert(DropStrings.warningTitle, isPresented: $showsWarning) {
                Button(DropStrings.warningAccept) { center.acknowledgeWarning(disableLights: false) }
                Button(DropStrings.warningDisable, role: .destructive) { center.acknowledgeWarning(disableLights: true) }
            } message: {
                Text(DropStrings.warningText)
            }
            .onAppear {
                if !center.warningAcknowledged { showsWarning = true }
            }
        }
    }

    // MARK: Sending

    private var sendSection: some View {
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
                                        .strokeBorder(Color.accentColor, lineWidth: preset == color ? 4 : 0)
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

            Picker(DropStrings.effect, selection: $effect) {
                Text(DropStrings.effectSolid).tag(DropEffect.solid)
                Text(DropStrings.effectFade).tag(DropEffect.slowFade)
            }
            .pickerStyle(.segmented)

            Stepper(value: $durationSeconds, in: 1...30) {
                LabeledContent(DropStrings.duration, value: DropStrings.seconds(durationSeconds))
            }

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

            VStack(alignment: .leading) {
                TextField(DropStrings.messagePlaceholder, text: $message)
                    .onChange(of: message) { _, value in message = Self.limited(value) }
                Text(DropStrings.messageBytes(message.utf8.count))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Button(action: send) {
                Text(DropStrings.dropButton)
                    .font(.title.weight(.heavy))
                    .frame(maxWidth: .infinity, minHeight: 56)
            }
            .buttonStyle(.borderedProminent)
            .tint(color.swiftUIColor)
            .foregroundStyle(color.isLight ? Color.black : Color.white)
            .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))

            if let feedback {
                Text(feedback)
                    .font(.footnote)
                    .foregroundStyle(feedbackIsError ? Color.red : Color.secondary)
            }
        } header: {
            Text(DropStrings.sendSection)
        } footer: {
            if center.isOrganizer { Text(DropStrings.organizerCanDrop) }
        }
    }

    private func send() {
        let fireAt: Date
        if let seconds = moment.seconds {
            fireAt = Date().addingTimeInterval(TimeInterval(seconds))
        } else {
            // The start of the chosen minute: a round time everyone can read.
            fireAt = Date(timeIntervalSince1970: (exactTime.timeIntervalSince1970 / 60).rounded(.down) * 60)
        }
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
                    ForEach([2, 6, 12, 24], id: \.self) { Text(DropStrings.hours($0)).tag($0) }
                }
                Button(DropStrings.makeCode) {
                    switch center.makePass(artistName: artistName, hours: passHours) {
                    case .success(let code):
                        madeCode = code
                        accessFeedback = nil
                    case .failure(let error):
                        madeCode = nil
                        accessFeedback = DropStrings.error(error)
                    }
                }
                if let madeCode {
                    QRCodeView(text: madeCode)
                        .frame(width: 240, height: 240)
                        .frame(maxWidth: .infinity)
                    Text(DropStrings.codeHint).font(.footnote).foregroundStyle(.secondary)
                    Button(DropStrings.copyCode) { UIPasteboard.general.string = madeCode }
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
                    Button(DropStrings.scanCode) { scanning = true }
                    TextField(DropStrings.pasteCode, text: $pastedCode)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button(DropStrings.unlock) { unlock(pastedCode) }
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
            Toggle(DropStrings.lightsToggle, isOn: $center.lightsEnabled)
            Toggle(DropStrings.torchToggle, isOn: $center.torchEnabled)
                .disabled(!center.lightsEnabled)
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
