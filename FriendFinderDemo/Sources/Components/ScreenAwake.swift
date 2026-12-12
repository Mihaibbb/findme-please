import SwiftUI
import UIKit

/// Keeps the screen on while the view is shown and, while `bright` is true, at full brightness.
/// Everything is restored when the view goes away, `bright` turns false or the app leaves the
/// foreground. Used by the QR screen: the screen stays on for the camera too, but only the code
/// a friend has to scan needs the brightness.
private struct KeepScreenAwake: ViewModifier {
    let bright: Bool
    @Environment(\.scenePhase) private var scenePhase
    @State private var savedBrightness: CGFloat?

    func body(content: Content) -> some View {
        content
            .onAppear(perform: apply)
            .onDisappear(perform: restore)
            .onChange(of: bright) { _, _ in apply() }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { apply() } else { restore() }
            }
    }

    @MainActor
    private var screen: UIScreen? {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first?.screen
    }

    private func apply() {
        UIApplication.shared.isIdleTimerDisabled = true
        guard bright else {
            restoreBrightness()
            return
        }
        guard let screen else { return }
        if savedBrightness == nil { savedBrightness = screen.brightness }
        screen.brightness = 1
    }

    private func restore() {
        restoreBrightness()
        UIApplication.shared.isIdleTimerDisabled = false
    }

    private func restoreBrightness() {
        if let saved = savedBrightness {
            screen?.brightness = saved
            savedBrightness = nil
        }
    }
}

extension View {
    /// The screen stays on while this view is shown; with `bright` it is also at full brightness.
    func keepsScreenAwakeAndBright(bright: Bool = true) -> some View {
        modifier(KeepScreenAwake(bright: bright))
    }
}
