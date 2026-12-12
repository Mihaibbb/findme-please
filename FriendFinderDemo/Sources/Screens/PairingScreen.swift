import SwiftUI

struct PairingScreen: View {
    let model: AppModel
    @State private var isScanning = false
    @State private var cameraDenied = false

    var body: some View {
        NavigationStack {
            content
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        DiagnosticsButton(model: model)
                    }
                }
        }
    }

    private var content: some View {
        VStack(spacing: 20) {
            Spacer()
            Text(Strings.pairingGreeting(model.status.displayName)).font(.title2)
            Text(Strings.pairingTitle).font(.largeTitle.bold()).multilineTextAlignment(.center)
            if let message = model.errorMessage {
                Text(message).foregroundStyle(.red).multilineTextAlignment(.center)
            }
            Button(Strings.createGroup) {
                model.errorMessage = nil
                model.createGroup()
            }
            .buttonStyle(.borderedProminent)
            Button(Strings.scanCode) {
                model.errorMessage = nil
                Task {
                    switch await CameraAccess.resolve() {
                    case .granted: isScanning = true
                    case .denied: cameraDenied = true
                    }
                }
            }
            .buttonStyle(.bordered)
            Text(Strings.pairingHelp)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Spacer()
        }
        .controlSize(.large)
        .padding()
        .sheet(isPresented: $isScanning) {
            ScanSheet(model: model, isPresented: $isScanning)
        }
        .alert(Strings.cameraDeniedTitle, isPresented: $cameraDenied) {
            Button(Strings.openSettings) { SystemSettings.open() }
            Button(Strings.cancel, role: .cancel) {}
        } message: {
            Text(Strings.cameraDeniedMessage)
        }
    }
}

/// The group QR code with a short hint. Shown from the root, because creating a group moves the
/// app past the pairing screen.
struct GroupCodeSheet: View {
    let payload: String
    let onDone: () -> Void

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                QRCodeView(text: payload)
                    .frame(maxWidth: 320)
                Text(Strings.groupCodeHint)
                    .font(.title3)
                    .multilineTextAlignment(.center)
                Spacer()
                Button(Strings.done, action: onDone)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
            }
            .padding()
            .navigationTitle(Strings.groupCodeTitle)
            .navigationBarTitleDisplayMode(.inline)
        }
        .presentationDetents([.large])
        .keepsScreenAwakeAndBright()
    }
}

private struct ScanSheet: View {
    let model: AppModel
    @Binding var isPresented: Bool

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                QRScannerView(
                    onCode: { text in
                        isPresented = false
                        model.join(qrText: text)
                    },
                    onUnavailable: {
                        isPresented = false
                        model.errorMessage = Strings.cameraUnavailable
                    }
                )
                .clipShape(RoundedRectangle(cornerRadius: 16))
                Text(Strings.scanHint).font(.callout).foregroundStyle(.secondary)
            }
            .padding()
            .navigationTitle(Strings.scanTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(Strings.cancel) { isPresented = false }
                }
            }
        }
    }
}

#Preview {
    PairingScreen(model: AppModel(finder: DemoFriendFinder(name: "Mihai")))
}

#Preview("Codul grupului") {
    GroupCodeSheet(payload: DemoFriendFinder.demoInvitePayload, onDone: {})
}
