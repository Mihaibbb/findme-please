import FriendFinderKit
import SwiftUI

/// "Profil": the app's settings, in plain words and in groups. My name, whether friends see my
/// position, the crowd map, the search switches, the permissions, the organizer switch and what
/// the app is. Every row lives here and nowhere else.
///
/// The form's structure depends only on what the build offers (a backend, an organizer key),
/// never on a value that changes every second, and the rows that show a changing value are
/// plain `Text`, so a scroll position survives the status arriving.
struct ProfileScreen: View {
    @Bindable var model: AppModel
    @State private var nameDraft = ""
    @FocusState private var nameFocused: Bool
    @Environment(\.scenePhase) private var scenePhase
    @Environment(DropSyncCenter.self) private var dropCenter: DropSyncCenter?

    private static let endAnchor = "profileEnd"

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                Form {
                    nameSection
                    recapSection
                    sharingSection
                    mapSection
                    searchSection
                    dropSyncSection
                    permissionsSection
                    venueSection
                    OrganizerSwitchSection(model: model)
                    aboutSection
                    Color.clear.frame(height: 1)
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets())
                        .id(Self.endAnchor)
                }
                .labelStyle(ProfileRowLabelStyle())
                .scrollDismissesKeyboard(.interactively)
                #if DEBUG
                .task {
                    // Screenshots: `-FFDemoProfileScroll bottom`.
                    guard UserDefaults.standard.string(forKey: "FFDemoProfileScroll") == "bottom" else { return }
                    try? await Task.sleep(for: .milliseconds(800))
                    proxy.scrollTo(Self.endAnchor, anchor: .bottom)
                }
                #endif
            }
            .navigationTitle(Strings.profileTitle.uppercased())
            .toolbarTitleDisplayMode(.inlineLarge)
            .task { await model.pings.refreshPermission() }
            .onChange(of: scenePhase) { _, phase in
                // Back from Settings: show what the person just changed.
                if phase == .active { Task { await model.pings.refreshPermission() } }
            }
        }
    }

    // MARK: Name

    private var nameSection: some View {
        Section {
            FFTextField(placeholder: Strings.profileNameLabel, text: $nameDraft, icon: "person.fill", focus: $nameFocused)
                .textContentType(.givenName)
                .submitLabel(.done)
                .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
                .onSubmit(commitName)
                .onAppear { nameDraft = model.status.displayName }
                .onChange(of: nameFocused) { _, focused in
                    if !focused { commitName() }
                }
                .onChange(of: model.status.displayName) { _, name in
                    if !nameFocused { nameDraft = name }
                }
        } footer: {
            Text(Strings.profileNameFooter)
        }
    }

    /// Keeps the new name when it is not empty; otherwise puts the old one back.
    private func commitName() {
        let trimmed = nameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            nameDraft = model.status.displayName
        } else if trimmed != model.status.displayName {
            model.setName(trimmed)
            nameDraft = trimmed
        }
    }

    // MARK: Recap

    /// The festival's recap, in the host's shell: one row that opens it (nothing when FindMe runs
    /// without a shell, because there is no recap to open). In debug builds a second row sends
    /// the "recap is ready" notification a few seconds later, for a live demo.
    @ViewBuilder
    private var recapSection: some View {
        if let openRecap = model.pings.openRecap {
            Section {
                Button(action: openRecap) {
                    HStack {
                        Label(ShellStrings.recapProfileRow, systemImage: "sparkles")
                        Spacer()
                        Text(ShellStrings.recapProfileRowDetail)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                #if DEBUG
                Button {
                    Task { await RecapNotice.schedule(festival: FestivalBrand.active.displayName, in: 6, pings: model.pings) }
                } label: {
                    Label {
                        Text(ShellStrings.recapSendNotification)
                    } icon: {
                        Image(systemName: "bell.badge").foregroundStyle(Color.white)
                    }
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                }
                #endif
            } footer: {
                #if DEBUG
                Text(ShellStrings.recapSendNotificationFooter)
                #endif
            }
        }
    }

    // MARK: Sharing

    private var sharingSection: some View {
        Section(label: Strings.profileSharingSection) {
            if model.status.isSharing {
                Label(Strings.sharingOn, systemImage: "location.fill")
                    .foregroundStyle(.primary)
                    .frame(minHeight: 44, alignment: .leading)
                Menu {
                    Button(Strings.pause15) { model.pauseSharing(.quarterHour) }
                    Button(Strings.pause60) { model.pauseSharing(.hour) }
                    Button(Strings.pauseUntilResumed) { model.pauseSharing(.untilResumed) }
                } label: {
                    Label(Strings.profilePause, systemImage: "pause.circle")
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                }
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    Label(Strings.pausedBannerTitle, systemImage: "location.slash.fill")
                    Text(model.status.sharingResumesAt.map(Strings.pausedUntil) ?? Strings.profilePausedUntilResumed)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .frame(minHeight: 44, alignment: .leading)
                Button { model.resumeSharing() } label: {
                    Label(Strings.profileResume, systemImage: "play.fill")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.ffProminent)
            }
        }
    }

    // MARK: Map and crowd

    @ViewBuilder
    private var mapSection: some View {
        if model.status.crowdAvailable {
            Section {
                Toggle(isOn: $model.showsCrowdLayer) {
                    Label(Strings.profileCrowdLayer, systemImage: "square.grid.3x3.fill")
                }
                .frame(minHeight: 44)
                Toggle(isOn: Binding(
                    get: { model.status.isCrowdSharing },
                    // Turning it on goes through the explanation; the switch follows the answer.
                    set: { on in
                        if on { model.openCrowdConsent() } else { model.answerCrowdConsent(share: false) }
                    }
                )) {
                    Label(Strings.profileCrowdHelp, systemImage: "person.2.fill")
                }
                .frame(minHeight: 44)
                Button { model.openCrowdConsent() } label: {
                    Label(Strings.profileCrowdWhat, systemImage: "info.circle")
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                }
            } header: {
                Text(Strings.profileMapSection).ffLabel()
            } footer: {
                Text(Strings.profileCrowdHelpFooter)
            }
        }
    }

    // MARK: Search

    private var searchSection: some View {
        Section {
            Toggle(isOn: Binding(get: { model.seeks.announces }, set: { model.seeks.announces = $0 })) {
                Label(Strings.seekToggle, systemImage: "bell.badge")
            }
            .frame(minHeight: 44)
            SeekAlertSettingRow()
                .frame(minHeight: 44)
            LiveSearchMenuRow(model: model)
                .frame(minHeight: 44)
        } header: {
            Text(Strings.profileSearchSection).ffLabel()
        } footer: {
            Text(Strings.profileSearchFooter)
        }
    }

    // MARK: Drop Sync

    /// The two switches of Drop Sync and the way in for a DJ with a code. Nothing when the build
    /// has no Drop Sync (no organizer key, or an engine without it). The organizer's own screen
    /// is under "Mod organizator".
    @ViewBuilder
    private var dropSyncSection: some View {
        if let center = dropCenter, center.isAvailable {
            Section {
                DropSyncSettingsRows()
                if !center.isOrganizer {
                    Button { center.showsDJ = true } label: {
                        Label(DropStrings.profileDJCode, systemImage: "qrcode.viewfinder")
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                }
            } header: {
                Text(DropStrings.profileSection).ffLabel()
            } footer: {
                Text(DropStrings.settingsFooter)
            }
        }
    }

    // MARK: Permissions

    private var permissionsSection: some View {
        Section(label: Strings.profileNotificationsSection) {
            ForEach(permissionRows) { row in
                ChecklistRow(row: row, onAsk: { model.requestPermissions() }, onSettings: { SystemSettings.open() })
                    .padding(.vertical, 4)
            }
        }
    }

    private var permissionRows: [PermissionRow] {
        var rows = PermissionChecklist.rows(status: model.status, notifications: model.pings.notificationPermission)
        rows.append(precisionRow)
        return rows
    }

    /// The Nearby Interaction permission has no query of its own; what is known is whether this
    /// phone can range at all and whether the last attempt was refused by the system. So the row
    /// never says "ok": without a failed attempt it says what the phone can do and where to look.
    private var precisionRow: PermissionRow {
        guard model.finder.isPrecisionSupported else {
            return PermissionRow(id: "precision", title: Strings.precisionTitle, message: Strings.precisionUnsupported, kind: .waiting)
        }
        if case .unavailable(reason: .sessionFailed) = model.precision.availability {
            return PermissionRow(
                id: "precision", title: Strings.precisionTitle, message: Strings.precisionFailed,
                kind: .warning, action: .settings
            )
        }
        return PermissionRow(id: "precision", title: Strings.precisionTitle, message: Strings.precisionReady, kind: .waiting, action: .settings)
    }

    // MARK: Venue

    @ViewBuilder
    private var venueSection: some View {
        if !VenueCatalog.plans.isEmpty {
            Section(label: Strings.profileVenueSection) {
                Button { VenueUI.shared.shows3D = true } label: {
                    Label(Strings.venue3D, systemImage: "cube.transparent")
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                }
            }
        }
    }

    // MARK: About

    private var aboutSection: some View {
        Section {
            LabeledContent(Strings.aboutVersion, value: Self.versionText)
                .frame(minHeight: 44)
            Button { model.showsDiagnostics = true } label: {
                Label(Strings.diagnosticsOpen, systemImage: "stethoscope")
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
            }
            if !VenueCatalog.plans.isEmpty {
                Text(Strings.venueCreditDetail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text(Strings.aboutSection).ffLabel()
        }
    }

    private static var versionText: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(version) (\(build))"
    }
}

#Preview("Profil") {
    ProfileScreen(model: AppModel(finder: DemoFriendFinder(name: "Mihai", inGroup: true, scene: .downtown) {
        $0.internetReachable = true
        $0.location = .whenInUse
    }))
}

#Preview("Profil, în pauză, fără backend") {
    ProfileScreen(model: AppModel(finder: DemoFriendFinder(name: "Mihai", inGroup: true) {
        $0.isSharing = false
        $0.crowdAvailable = false
        $0.venueAvailable = false
        $0.announcementsAvailable = false
    }))
}


/// Every icon of a row in one column of the same width, so the texts start at the same x
/// whatever the symbol's own width ("person.2.fill" is wider than "info.circle").
private struct ProfileRowLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 12) {
            configuration.icon.frame(width: 32, alignment: .center)
            configuration.title.foregroundStyle(Color.white)
        }
    }
}
