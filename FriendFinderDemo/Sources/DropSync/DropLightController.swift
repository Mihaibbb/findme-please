import AVFoundation
import UIKit

/// The hardware side of a drop: screen brightness, torch, haptics and the idle timer. Everything
/// it changes it restores in `end()`: the brightness and idle-timer setting from before, the
/// torch off.
///
/// The torch needs no camera permission. It is not available while another app (or this one's
/// QR scanner) holds the camera; then the drop goes on without it.
@MainActor
final class DropLightController {
    private var savedBrightness: CGFloat?
    private var savedIdleTimerDisabled: Bool?
    private var torchIsOn = false

    private var screen: UIScreen? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return (scenes.first { $0.activationState == .foregroundActive } ?? scenes.first)?.screen
    }

    /// Keeps the screen on and raises it to full brightness. `brighten` false only keeps it on.
    func begin(brighten: Bool) {
        if savedIdleTimerDisabled == nil {
            savedIdleTimerDisabled = UIApplication.shared.isIdleTimerDisabled
        }
        UIApplication.shared.isIdleTimerDisabled = true
        guard brighten, let screen else { return }
        if savedBrightness == nil { savedBrightness = screen.brightness }
        screen.brightness = 1
    }

    /// One firm vibration at the moment of the drop.
    func vibrate() {
        let generator = UINotificationFeedbackGenerator()
        generator.prepare()
        generator.notificationOccurred(.success)
    }

    /// Turns the torch on at full level, or off. Never toggled faster than the drop itself.
    func setTorch(_ on: Bool) {
        guard on != torchIsOn,
              let device = AVCaptureDevice.default(for: .video),
              device.hasTorch, device.isTorchAvailable else { return }
        do {
            try device.lockForConfiguration()
            defer { device.unlockForConfiguration() }
            if on {
                try device.setTorchModeOn(level: AVCaptureDevice.maxAvailableTorchLevel)
            } else {
                device.torchMode = .off
            }
            torchIsOn = on
        } catch {
            // Busy or unavailable: the drop goes on without the torch.
        }
    }

    /// Back to normal: torch off, brightness and idle timer as they were before `begin`.
    func end() {
        setTorch(false)
        torchIsOn = false
        if let saved = savedBrightness {
            screen?.brightness = saved
            savedBrightness = nil
        }
        if let saved = savedIdleTimerDisabled {
            UIApplication.shared.isIdleTimerDisabled = saved
            savedIdleTimerDisabled = nil
        }
    }
}
