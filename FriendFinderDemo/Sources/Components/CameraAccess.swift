import AVFoundation

/// Camera permission, resolved before the scanner view is shown so a refusal never leaves a black
/// view behind. Asked only when the QR screen's "Scanează" half is first shown.
enum CameraAccess {
    enum Outcome { case granted, denied }

    static func resolve() async -> Outcome {
        #if DEBUG
        // Screenshots on the simulator: `-FFDemoNoCamera YES` answers "denied" without the
        // system prompt (which the command line cannot tap away and which hides the screen).
        if UserDefaults.standard.bool(forKey: "FFDemoNoCamera") { return .denied }
        #endif
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: return .granted
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: .video) ? .granted : .denied
        default: return .denied
        }
    }
}
