import FriendFinderKit
import SwiftUI

/// One screen for both halves of pairing, opened from the map's QR button, from the pairing
/// screen and after a group is created. A two-pill switch at the bottom (within thumb reach)
/// chooses "Scanează" (the camera, to join a friend's group) or "Codul meu" (my group's QR code
/// for others to scan). It opens on "Codul meu" when this phone is in a group, on "Scanează"
/// when it is not; `AppModel.shownQR` can ask for either.
///
/// The camera permission is asked only when "Scanează" is first shown. The screen is brighter
/// only while the code is visible. The invite text is read when drawn, kept in no property and
/// never logged or copied.
struct QRScreen: View {
    let model: AppModel
    @State private var mode: QRMode
    /// A scanned code of another group, waiting for the answer to the question about replacing
    /// this phone's group. Cleared when answered.
    @State private var pendingJoin: PendingJoin?
    /// Why the last scanned code was not taken, shown under the camera.
    @State private var scanMessage: String?
    @State private var rearmToken = 0
    @State private var rearmTask: Task<Void, Never>?

    private struct PendingJoin: Identifiable {
        let id = UUID()
        let text: String
        let inviterName: String
    }

    init(model: AppModel) {
        self.model = model
        _mode = State(initialValue: model.shownQR ?? (model.status.group == nil ? .scan : .myCode))
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            pane
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Color(.systemGroupedBackground))
        .safeAreaInset(edge: .bottom, spacing: 0) {
            QRPillSwitch(selection: $mode)
                .padding(.horizontal, 20)
                .padding(.top, 8)
                .padding(.bottom, 12)
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(32)
        .keepsScreenAwakeAndBright(bright: mode == .myCode && model.status.group != nil)
        .onChange(of: model.shownQR) { _, requested in
            if let requested { mode = requested }
        }
        .onChange(of: mode) { _, _ in scanMessage = nil }
        .onDisappear { rearmTask?.cancel() }
        .alert(
            Strings.qrReplaceTitle,
            isPresented: Binding(get: { pendingJoin != nil }, set: { if !$0 { pendingJoin = nil } }),
            presenting: pendingJoin
        ) { pending in
            Button(Strings.qrReplaceConfirm, role: .destructive) { complete(join: pending.text) }
            Button(Strings.qrReplaceKeep, role: .cancel) { scheduleRearm(after: .zero) }
        } message: { pending in
            Text(Strings.qrReplaceMessage(inviter: pending.inviterName))
        }
    }

    /// The title of the half on screen and a round close button, in place of a navigation bar.
    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            // With no group there is no code yet: the title must not promise one.
            Text(mode == .scan ? Strings.scanTitle : (model.status.group == nil ? Strings.qrPillMyCode : Strings.groupCodeTitle))
                .font(.title2.bold())
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
            Button { model.shownQR = nil } label: {
                Image(systemName: "xmark")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(Color.primary)
                    .frame(width: 36, height: 36)
                    .glassCircle(interactive: true)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Strings.done)
        }
        .padding(.leading, 24)
        .padding(.trailing, 14)
        .padding(.top, 22)
        .padding(.bottom, 6)
    }

    @ViewBuilder
    private var pane: some View {
        switch mode {
        case .scan:
            QRScanPane(message: scanMessage, rearmToken: rearmToken, onCode: handle(scanned:))
                .transition(.opacity)
        case .myCode:
            QRCodePane(
                payload: model.status.group == nil ? nil : model.currentInvitePayload,
                onMakeGroup: {
                    model.errorMessage = nil
                    model.createGroup()
                    mode = .myCode
                }
            )
            .transition(.opacity)
        }
    }

    // MARK: Scanning

    private func handle(scanned text: String) {
        let invite: GroupInvite
        do {
            invite = try GroupInvite(qrPayload: text)
        } catch {
            scanMessage = Strings.invalidInvite
            scheduleRearm(after: .seconds(1.5))
            return
        }
        guard model.status.group != nil else {
            complete(join: text)
            return
        }
        if invite == model.finder.currentInvite() {
            scanMessage = Strings.qrAlreadyInGroup
            scheduleRearm(after: .seconds(1.5))
        } else {
            pendingJoin = PendingJoin(text: text, inviterName: invite.inviterName)
        }
    }

    private func complete(join text: String) {
        pendingJoin = nil
        if model.join(qrText: text) {
            model.shownQR = nil
        } else {
            scanMessage = model.errorMessage ?? Strings.joinFailed
            model.errorMessage = nil
            scheduleRearm(after: .seconds(1.5))
        }
    }

    /// The scanner reports one code and stops; this lets it look again, after a pause so the same
    /// code is not read in a loop.
    private func scheduleRearm(after delay: Duration) {
        rearmTask?.cancel()
        rearmTask = Task { @MainActor in
            if delay > .zero { try? await Task.sleep(for: delay) }
            guard !Task.isCancelled else { return }
            rearmToken &+= 1
        }
    }
}

// MARK: - Codul meu

private struct QRCodePane: View {
    /// The invite text, or `nil` when this phone is in no group.
    let payload: String?
    let onMakeGroup: () -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                if let payload {
                    QRCodeView(text: payload)
                        .frame(maxWidth: 280)
                        .padding(14)
                        .background(Color.white, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
                        .shadow(color: .black.opacity(0.10), radius: 18, y: 8)
                        .padding(.top, 8)
                    Text(Strings.qrMyCodeHint)
                        .font(.body)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 12)
                } else {
                    Image(systemName: "person.3")
                        .font(.system(size: 48))
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    Text(Strings.qrNoGroupTitle)
                        .font(.title2.bold())
                        .multilineTextAlignment(.center)
                    Text(Strings.qrNoGroupExplanation)
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    Button(action: onMakeGroup) {
                        Text(Strings.qrMakeGroup)
                            .frame(maxWidth: .infinity, minHeight: 28)
                    }
                    .buttonStyle(.ffProminent)
                    .controlSize(.large)
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity)
        }
    }
}

// MARK: - Scanează

/// The camera, with its states. The permission is requested here, when the pane first appears.
private struct QRScanPane: View {
    let message: String?
    let rearmToken: Int
    let onCode: (String) -> Void

    private enum Camera { case checking, ready, denied, unavailable }

    @State private var camera = Camera.checking
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        VStack(spacing: 16) {
            switch camera {
            case .checking:
                ProgressView(Strings.qrCameraStarting)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .ready:
                QRScannerView(
                    onCode: onCode,
                    onUnavailable: { camera = .unavailable },
                    rearmToken: rearmToken
                )
                .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
                .overlay {
                    // Where to hold the code: a light frame in the middle of the picture.
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .strokeBorder(.white.opacity(0.9), lineWidth: 3)
                        .frame(width: 220, height: 220)
                        .shadow(color: .black.opacity(0.35), radius: 6)
                        .accessibilityHidden(true)
                }
                .accessibilityLabel(Strings.scanTitle)
                // A problem is marked by the sign, not by red letters: red text on this
                // background is under 4.5:1.
                Label {
                    Text(message ?? Strings.scanHint)
                } icon: {
                    if message != nil {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
                    }
                }
                .font(message == nil ? .callout : .callout.weight(.semibold))
                .foregroundStyle(Color.primary)
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(message == nil ? [] : .updatesFrequently)
            case .denied:
                notice(Strings.cameraDeniedTitle, detail: Strings.cameraDeniedMessage, symbol: "camera.fill") {
                    Button { SystemSettings.open() } label: {
                        Text(Strings.openSettings).frame(maxWidth: .infinity, minHeight: 28)
                    }
                    .buttonStyle(.ffProminent)
                    .controlSize(.large)
                }
            case .unavailable:
                notice(Strings.cameraUnavailable, detail: nil, symbol: "camera.fill") { EmptyView() }
            }
        }
        .padding(20)
        .task { await resolve() }
        .onChange(of: scenePhase) { _, phase in
            // Back from Settings with the permission given.
            if phase == .active, camera == .denied { Task { await resolve() } }
        }
    }

    private func resolve() async {
        guard camera == .checking || camera == .denied else { return }
        camera = await CameraAccess.resolve() == .granted ? .ready : .denied
    }

    private func notice<Action: View>(
        _ title: String, detail: String?, symbol: String, @ViewBuilder action: () -> Action
    ) -> some View {
        ScrollView {
            VStack(spacing: 16) {
                Image(systemName: symbol)
                    .font(.system(size: 48))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Text(title).font(.title3.bold()).multilineTextAlignment(.center)
                if let detail {
                    Text(detail).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                action()
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 24)
        }
    }
}

#Preview("Codul meu") {
    QRScreen(model: AppModel(
        finder: DemoFriendFinder(name: "Mihai", inGroup: true, scene: .downtown),
        defaults: UserDefaults(suiteName: "preview-qr") ?? .standard
    ))
}

#Preview("Fără grup") {
    QRScreen(model: AppModel(
        finder: DemoFriendFinder(name: "Mihai"),
        defaults: UserDefaults(suiteName: "preview-qr") ?? .standard
    ))
}
