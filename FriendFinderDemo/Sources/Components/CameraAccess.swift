import AVFoundation

/// Camera permission, resolved before the scanner view is shown so a refusal never leaves a black
/// view behind. Asked only when the QR screen's "Scanează" half is first shown.
enum CameraAccess {
    enum Outcome { case granted, denied }

    static func resolve() async -> Outcome {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: .granted
        case .notDetermined: await AVCaptureDevice.requestAccess(for: .video) ? .granted : .denied
        default: .denied
        }
    }
}
