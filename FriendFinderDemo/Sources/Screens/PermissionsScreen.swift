import FriendFinderKit
import SwiftUI

/// One line of the permissions checklist.
struct PermissionRow: Identifiable, Equatable {
    enum Kind: Equatable { case ok, warning, problem, waiting }
    enum Action: Equatable {
        /// Opens this app's page in Settings.
        case settings
        /// Asks for the permission again, through the same start intent as "Continuă".
        case ask
    }

    let id: String
    let title: String
    let message: String
    let kind: Kind
    var action: Action?
}

/// Turns the package's status into checklist rows. Pure.
enum PermissionChecklist {
    static func rows(status: FriendFinderStatus, notifications: NotificationPermission) -> [PermissionRow] {
        [bluetooth(status.bluetooth), location(status.location), notification(notifications)]
    }

    private static func bluetooth(_ state: BluetoothStatus) -> PermissionRow {
        let title = Strings.permBluetoothTitle
        switch state {
        case .ready:
            return PermissionRow(id: "bluetooth", title: title, message: Strings.permBluetoothReady, kind: .ok)
        case .unauthorized:
            return PermissionRow(
                id: "bluetooth", title: title, message: Strings.bannerBluetoothUnauthorized,
                kind: .problem, action: .settings
            )
        case .poweredOff:
            return PermissionRow(
                id: "bluetooth", title: title, message: Strings.bannerBluetoothOff, kind: .problem
            )
        case .unsupported:
            return PermissionRow(id: "bluetooth", title: title, message: Strings.permBluetoothUnsupported, kind: .problem)
        case .unknown:
            return PermissionRow(id: "bluetooth", title: title, message: Strings.permBluetoothChecking, kind: .waiting)
        }
    }

    private static func location(_ state: LocationPermission) -> PermissionRow {
        let title = Strings.permLocationTitle
        switch state {
        case .always:
            return PermissionRow(id: "location", title: title, message: Strings.permLocationAlways, kind: .ok)
        case .whenInUse:
            // A soft warning: finding friends works, only the locked phone does not.
            return PermissionRow(
                id: "location", title: title, message: Strings.permLocationWhenInUse,
                kind: .warning, action: .settings
            )
        case .denied:
            return PermissionRow(
                id: "location", title: title, message: Strings.bannerLocationDenied,
                kind: .problem, action: .settings
            )
        case .notDetermined:
            return PermissionRow(
                id: "location", title: title, message: Strings.permLocationUnset,
                kind: .waiting, action: .ask
            )
        }
    }

    private static func notification(_ state: NotificationPermission) -> PermissionRow {
        let title = Strings.permNotificationsTitle
        switch state {
        case .allowed:
            return PermissionRow(id: "notifications", title: title, message: Strings.permNotificationsAllowed, kind: .ok)
        case .denied:
            return PermissionRow(
                id: "notifications", title: title, message: Strings.permNotificationsDenied,
                kind: .warning, action: .settings
            )
        case .notDetermined:
            return PermissionRow(
                id: "notifications", title: title, message: Strings.permNotificationsUnset,
                kind: .waiting, action: .ask
            )
        case .unknown:
            return PermissionRow(id: "notifications", title: title, message: Strings.permNotificationsChecking, kind: .waiting)
        }
    }
}

/// Why the app needs each permission and what to pick, then a checklist driven by the status.
/// Shown once after the name screen, and again from the friends screen.
struct PermissionsScreen: View {
    let model: AppModel
    /// Label of the button that leaves the screen once the person has seen the checklist.
    let finishTitle: String
    let onFinish: () -> Void

    @State private var requested = false
    @State private var showsCrowdConsent = false

    private var showsChecklist: Bool { requested || model.permissionsCompleted }

    var body: some View {
        PermissionsContent(
            rows: PermissionChecklist.rows(status: model.status, notifications: model.pings.notificationPermission),
            showsChecklist: showsChecklist,
            finishTitle: finishTitle,
            onContinue: {
                requested = true
                model.requestPermissions()
            },
            onAsk: { model.requestPermissions() },
            onSettings: { SystemSettings.open() },
            onFinish: {
                model.completePermissions()
                onFinish()
            },
            crowd: model.status.crowdAvailable
                ? CrowdChoice(isOn: model.status.isCrowdSharing, onMore: { showsCrowdConsent = true })
                : nil
        )
        .task { await model.pings.refreshPermission() }
        .sheet(isPresented: $showsCrowdConsent) {
            CrowdConsentCard(
                isOn: model.status.isCrowdSharing,
                onAnswer: { share in
                    model.answerCrowdConsent(share: share)
                    showsCrowdConsent = false
                },
                onClose: {
                    model.closeCrowdConsent()
                    showsCrowdConsent = false
                }
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
    }
}

/// The layout of the permissions screen, free of the model so previews can fill it with any state.
struct PermissionsContent: View {
    let rows: [PermissionRow]
    let showsChecklist: Bool
    let finishTitle: String
    let onContinue: () -> Void
    let onAsk: () -> Void
    let onSettings: () -> Void
    let onFinish: () -> Void
    /// The optional crowd counting, when the crowd service is there.
    var crowd: CrowdChoice?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text(showsChecklist ? Strings.permissionsOpen : Strings.permissionsTitle).font(.largeTitle.bold())
                if showsChecklist {
                    VStack(alignment: .leading, spacing: 16) {
                        ForEach(rows) { row in
                            ChecklistRow(row: row, onAsk: onAsk, onSettings: onSettings)
                        }
                    }
                    if let crowd { CrowdChoiceRow(choice: crowd) }
                    Text(Strings.permCameraNote).font(.footnote).foregroundStyle(.secondary)
                    Button(finishTitle, action: onFinish)
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .frame(maxWidth: .infinity)
                } else {
                    Text(Strings.permissionsIntro).foregroundStyle(.secondary)
                    Reason(icon: "dot.radiowaves.left.and.right", title: Strings.permBluetoothTitle, why: Strings.permBluetoothWhy)
                    Reason(
                        icon: "location.fill", title: Strings.permLocationTitle,
                        why: Strings.permLocationWhy, advice: Strings.permLocationAdvice
                    )
                    Reason(icon: "bell.fill", title: Strings.permNotificationsTitle, why: Strings.permNotificationsWhy)
                    if let crowd { CrowdChoiceRow(choice: crowd) }
                    Text(Strings.permCameraNote).font(.footnote).foregroundStyle(.secondary)
                    Button(Strings.permContinue, action: onContinue)
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .frame(maxWidth: .infinity)
                }
            }
            .padding()
        }
    }
}

/// The crowd row of the permissions screen: optional, off until the person turns it on.
struct CrowdChoice {
    let isOn: Bool
    let onMore: () -> Void
}

private struct CrowdChoiceRow: View {
    let choice: CrowdChoice

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: "person.3.sequence.fill")
                .font(.title2)
                .foregroundStyle(choice.isOn ? Color.green : .secondary)
                .frame(width: 32)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                Text(Strings.permCrowdTitle).font(.headline)
                Text(choice.isOn ? Strings.permCrowdOn : Strings.permCrowdOff)
                Button(Strings.permCrowdMore, action: choice.onMore).buttonStyle(.bordered)
            }
        }
        .accessibilityElement(children: .contain)
    }
}

private struct Reason: View {
    let icon: String
    let title: String
    let why: String
    var advice: String?

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: icon)
                .font(.title2)
                .foregroundStyle(.tint)
                .frame(width: 32)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(why)
                if let advice {
                    Text(advice).foregroundStyle(.secondary)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct ChecklistRow: View {
    let row: PermissionRow
    let onAsk: () -> Void
    let onSettings: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol)
                .font(.title2)
                .foregroundStyle(color)
                .frame(width: 32)
                .accessibilityLabel(label)
            VStack(alignment: .leading, spacing: 6) {
                Text(row.title).font(.headline)
                Text(row.message)
                switch row.action {
                case .settings:
                    Button(Strings.openSettings, action: onSettings).buttonStyle(.bordered)
                case .ask:
                    Button(Strings.permAsk, action: onAsk).buttonStyle(.bordered)
                case nil:
                    EmptyView()
                }
            }
        }
        .accessibilityElement(children: .contain)
    }

    private var symbol: String {
        switch row.kind {
        case .ok: "checkmark.circle.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .problem: "xmark.octagon.fill"
        case .waiting: "clock.fill"
        }
    }

    private var color: Color {
        switch row.kind {
        case .ok: .green
        case .warning: .orange
        case .problem: .red
        case .waiting: .gray
        }
    }

    private var label: String {
        switch row.kind {
        case .ok: Strings.permOK
        case .warning: Strings.permWarning
        case .problem: Strings.permProblem
        case .waiting: Strings.permWaiting
        }
    }
}

#Preview("Explicație") {
    PermissionsScreen(model: AppModel(finder: DemoFriendFinder(name: "Mihai")), finishTitle: Strings.permNext, onFinish: {})
}

#Preview("Listă, totul în regulă") {
    PermissionsContent(
        rows: PermissionChecklist.rows(
            status: FriendFinderStatus(bluetooth: .ready, location: .always), notifications: .allowed
        ),
        showsChecklist: true, finishTitle: Strings.permNext,
        onContinue: {}, onAsk: {}, onSettings: {}, onFinish: {}
    )
}

#Preview("Listă, cu probleme") {
    PermissionsContent(
        rows: PermissionChecklist.rows(
            status: FriendFinderStatus(bluetooth: .poweredOff, location: .whenInUse), notifications: .denied
        ),
        showsChecklist: true, finishTitle: Strings.done,
        onContinue: {}, onAsk: {}, onSettings: {}, onFinish: {},
        crowd: CrowdChoice(isOn: false, onMore: {})
    )
}

#Preview("Listă, locație refuzată") {
    PermissionsContent(
        rows: PermissionChecklist.rows(
            status: FriendFinderStatus(bluetooth: .unauthorized, location: .denied), notifications: .notDetermined
        ),
        showsChecklist: true, finishTitle: Strings.done,
        onContinue: {}, onAsk: {}, onSettings: {}, onFinish: {}
    )
}
