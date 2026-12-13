import SwiftUI

/// The two Drop Sync switches of this phone, ready to drop into any settings page (the Profil
/// page puts it in a `Form` or `List`):
///
///     Section { DropSyncSettingsRows() } footer: { Text(DropStrings.settingsFooter) }
///
/// or, with the footer included, `DropSyncSettingsSection()`.
///
/// "Particip la Drop Sync" is on by default; "Și lanterna" is off by default and greyed out
/// while the first one is off. The rows show nothing when Drop Sync is not available (no
/// organizer public key in the build, or no engine that offers it), so the page needs no check
/// of its own. They read the one `DropSyncCenter` that `.dropSync(finder:)` puts in the
/// environment; the choices are kept in UserDefaults by the center.
struct DropSyncSettingsRows: View {
    @Environment(DropSyncCenter.self) private var center: DropSyncCenter?

    var body: some View {
        if let center, center.isAvailable {
            @Bindable var center = center
            Toggle(DropStrings.participateToggle, isOn: $center.participates)
            Toggle(DropStrings.torchToggle, isOn: $center.torchEnabled)
                .disabled(!center.participates)
        }
    }
}

/// `DropSyncSettingsRows` in a section with its footer; nothing when Drop Sync is not available.
struct DropSyncSettingsSection: View {
    @Environment(DropSyncCenter.self) private var center: DropSyncCenter?

    var body: some View {
        if let center, center.isAvailable {
            Section {
                DropSyncSettingsRows()
            } header: {
                Text(DropStrings.settingsSection)
            } footer: {
                Text(DropStrings.settingsFooter)
            }
        }
    }
}
