import AVFoundation

/// Camera permission, resolved before the scanner sheet is presented so a refusal never
/// leaves a black sheet behind.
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
