import FriendFinderKit
import SwiftUI

/// "Prin apropiere": one sheet, one thing per step, the buttons at the bottom where the thumb is.
/// The package decides what happens; this draws the phase it reports. The code is drawn from the
/// phase, held in no property of ours, and read aloud only digit by digit when it has focus.
struct NearbyPairingSheet: View {
    let model: AppModel
    @Environment(\.scenePhase) private var scenePhase
    @ScaledMetric(relativeTo: .largeTitle) private var digitSize = 60.0
    @ScaledMetric(relativeTo: .largeTitle) private var iconSize = 72.0

    private var center: NearbyPairingCenter { model.nearby }
    private var step: NearbyPairingCenter.Step { center.step }
    private var name: String? { center.otherName }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 22) {
                    content
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 24)
                .padding(.top, 20)
                .padding(.bottom, 16)
                .animation(.snappy(duration: 0.25), value: step)
            }
            .scrollBounceBehavior(.basedOnSize)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if step != .done {
                    buttons
                        .padding(.horizontal, 20)
                        .padding(.top, 12)
                        .padding(.bottom, 8)
                        .background(.bar)
                }
            }
            .navigationTitle(Strings.nearbyTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(Strings.nearbyClose) { center.cancelFromButton() }
                }
            }
        }
        .presentationDetents([.large])
        .keepsScreenAwakeAndBright(bright: false)
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { center.appWentToBackground() }
        }
        .onDisappear { center.sheetClosed() }
    }

    // MARK: Steps

    @ViewBuilder
    private var content: some View {
        switch step {
        case .askingToLeaveGroup:
            icon("person.2.slash", tint: .orange)
            title(Strings.qrReplaceTitle)
            message(Strings.nearbyReplaceMessage)
        case .searching:
            title(Strings.nearbySearchingTitle)
            RingStage(startedAt: center.startedAt) { TwoPhonesArt() }
            message(Strings.nearbySearchingBody(role: center.role))
        case .found:
            title(Strings.nearbyFoundTitle(name: name))
            RingStage(startedAt: center.startedAt) {
                Image(systemName: "iphone.gen3.radiowaves.left.and.right")
                    .font(.system(size: iconSize, weight: .light))
                    .foregroundStyle(.tint)
                    .symbolEffect(.variableColor.iterative, options: .repeating)
                    .accessibilityHidden(true)
            }
            message(Strings.nearbyFoundBody)
        case .code:
            title(Strings.nearbyCodeTitle(role: center.role, name: name))
            RingStage(startedAt: center.startedAt) { codeDigits }
            Text(Strings.nearbyCodeInstruction(name: name))
                .font(.title3.weight(.semibold))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            message(Strings.nearbyCodeWhy(role: center.role, name: name))
        case .waiting:
            title(Strings.nearbyWaitingTitle(name: name))
            RingStage(startedAt: center.startedAt) {
                ProgressView()
                    .controlSize(.large)
                    .accessibilityHidden(true)
            }
            message(Strings.nearbyWaitingBody)
        case .done:
            icon("checkmark.circle.fill", tint: .green)
            title(Strings.nearbyDoneTitle(role: center.role, name: name))
        case let .failed(failure):
            let text = failureText(failure)
            icon(failure == .cancelled ? "iphone.slash" : "exclamationmark.triangle.fill", tint: .orange)
            title(text.title)
            message(text.body)
        case .leftTheApp:
            icon("iphone.slash", tint: .orange)
            title(Strings.nearbyFailLeftAppTitle)
            message(Strings.nearbyFailLeftAppBody)
        }
    }

    /// The four digits, large. Read aloud as separate digits, and only when focused.
    @ViewBuilder
    private var codeDigits: some View {
        if let code = center.code {
            Text(code)
                .font(.system(size: digitSize, weight: .bold, design: .rounded))
                .monospacedDigit()
                .tracking(digitSize * 0.12)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .privacySensitive()
                .accessibilityLabel(Strings.nearbyCodeLabel)
                .accessibilityValue(Strings.nearbyCodeSpoken(code))
        }
    }

    private func title(_ text: String) -> some View {
        Text(text)
            .font(.title.bold())
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }

    private func message(_ text: String) -> some View {
        Text(text)
            .font(.body)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func icon(_ symbol: String, tint: Color) -> some View {
        Image(systemName: symbol)
            .font(.system(size: iconSize, weight: .regular))
            .foregroundStyle(tint)
            .symbolEffect(.bounce, value: step)
            .padding(.top, 24)
            .accessibilityHidden(true)
    }

    private func failureText(_ failure: PairingFailure) -> (title: String, body: String) {
        switch failure {
        case .timedOut:
            if center.role == .inviter, center.confirmed {
                return (Strings.nearbyFailTimedOutTitle, Strings.nearbyFailTimedOutAfterConfirmBody(name: name))
            }
            return (Strings.nearbyFailTimedOutTitle, Strings.nearbyFailTimedOutBody)
        case .cancelled:
            return (Strings.nearbyFailLeftAppTitle, Strings.nearbyFailLeftAppBody)
        case .severalNearby:
            return (Strings.nearbyFailSeveralTitle, Strings.nearbyFailSeveralBody)
        case .movedAway:
            return (Strings.nearbyFailMovedAwayTitle, Strings.nearbyFailMovedAwayBody)
        case .codeRejected:
            return (Strings.nearbyFailRejectedTitle, Strings.nearbyFailRejectedBody)
        case .peerCancelled:
            return (Strings.nearbyFailPeerCancelledTitle(name: name), Strings.nearbyFailPeerCancelledBody)
        case .peerSawDifferentCode:
            return (Strings.nearbyFailPeerDifferentTitle, Strings.nearbyFailPeerDifferentBody)
        case .protocolError:
            return (Strings.nearbyFailProtocolTitle, Strings.nearbyFailProtocolBody)
        case .interrupted:
            return (Strings.nearbyFailInterruptedTitle, Strings.nearbyFailInterruptedBody)
        }
    }

    // MARK: Buttons

    @ViewBuilder
    private var buttons: some View {
        GlassContainer(spacing: 10) {
            VStack(spacing: 10) {
                switch step {
                case .askingToLeaveGroup:
                    button(Strings.nearbyReplaceContinue, style: .prominent, role: .destructive) { center.begin() }
                    button(Strings.qrReplaceKeep, style: .plain) { center.cancelFromButton() }
                case .searching, .found, .waiting:
                    button(Strings.nearbyCancel, style: .plain) { center.cancelFromButton() }
                case .code:
                    button(Strings.nearbySame, style: .prominent) { center.confirmCode() }
                    button(Strings.nearbyDifferent, style: .plain) { center.rejectCode() }
                case .done:
                    EmptyView()
                case .failed, .leftTheApp:
                    button(Strings.nearbyTryAgain, style: .prominent) { center.begin() }
                    button(Strings.nearbyClose, style: .plain) { center.cancelFromButton() }
                }
            }
        }
        .controlSize(.large)
    }

    private enum ButtonKind { case prominent, plain }

    @ViewBuilder
    private func button(
        _ title: String, style: ButtonKind, role: ButtonRole? = nil, action: @escaping () -> Void
    ) -> some View {
        Button(role: role, action: action) {
            Text(title).frame(maxWidth: .infinity)
        }
        .buttonStyle(style == .prominent ? FFButtonStyle.ffProminent : FFButtonStyle.ffGlass)
    }
}

#Preview("Prin apropiere") {
    NearbyPairingSheet(model: AppModel(finder: DemoFriendFinder(name: "Mihai", inGroup: true, scene: .downtown)))
}
