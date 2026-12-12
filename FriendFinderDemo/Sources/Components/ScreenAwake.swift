import SwiftUI
import UIKit

/// Keeps the screen on and at full brightness while the view is shown, then restores both. Used
/// for the group QR code, which a friend has to be able to scan.
private struct KeepScreenAwake: ViewModifier {
    @Environment(\.scenePhase) private var scenePhase
    @State private var savedBrightness: CGFloat?

    func body(content: Content) -> some View {
        content
            .onAppear(perform: apply)
            .onDisappear(perform: restore)
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { apply() } else { restore() }
            }
    }

    @MainActor
    private var screen: UIScreen? {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first?.screen
    }

    private func apply() {
        guard let screen else { return }
        if savedBrightness == nil { savedBrightness = screen.brightness }
        screen.brightness = 1
        UIApplication.shared.isIdleTimerDisabled = true
    }

    private func restore() {
        if let saved = savedBrightness {
            screen?.brightness = saved
            savedBrightness = nil
        }
        UIApplication.shared.isIdleTimerDisabled = false
    }
}

extension View {
    func keepsScreenAwakeAndBright() -> some View {
        modifier(KeepScreenAwake())
    }
}
