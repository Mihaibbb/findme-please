import AVFoundation
import SwiftUI
import UIKit

/// Camera view that reports the first QR code it sees. Adapted from the scanner in Bitchat's
/// VerificationViews (Unlicense), reduced to a plain view controller.
struct QRScannerView: UIViewControllerRepresentable {
    let onCode: (String) -> Void
    let onUnavailable: () -> Void
    /// Changing this value makes the scanner report a code again; it reports only the first code
    /// it sees until then. The screen uses it after an invalid code or a refused question.
    var rearmToken = 0

    func makeUIViewController(context: Context) -> ScannerViewController {
        let controller = ScannerViewController()
        controller.onCode = onCode
        controller.onUnavailable = onUnavailable
        return controller
    }

    func updateUIViewController(_ controller: ScannerViewController, context: Context) {
        controller.onCode = onCode
        controller.onUnavailable = onUnavailable
        if controller.rearmToken != rearmToken {
            controller.rearmToken = rearmToken
            controller.rearm()
        }
    }

    /// The session stops when the view leaves the hierarchy without a disappearance callback.
    static func dismantleUIViewController(_ controller: ScannerViewController, coordinator: ()) {
        controller.stopSession()
    }
}

/// Owns the capture session; start and stop run off the main thread.
final class SessionBox: @unchecked Sendable {
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "app.findme.scanner")

    func start() { queue.async { if !self.session.isRunning { self.session.startRunning() } } }
    func stop() { queue.async { if self.session.isRunning { self.session.stopRunning() } } }
}

@MainActor
final class ScannerViewController: UIViewController, @preconcurrency AVCaptureMetadataOutputObjectsDelegate {
    var onCode: (String) -> Void = { _ in }
    var onUnavailable: () -> Void = {}

    var rearmToken = 0

    private let box = SessionBox()
    private let previewLayer = AVCaptureVideoPreviewLayer()
    private var isConfigured = false
    private var didReport = false
    private var didRequestAccess = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        previewLayer.videoGravity = .resizeAspectFill
        previewLayer.session = box.session
        view.layer.addSublayer(previewLayer)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        previewLayer.frame = view.bounds
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if isConfigured { box.start() }
    }

    /// Starts only once the sheet is fully presented, so a failure can dismiss it reliably.
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !didRequestAccess else { return }
        didRequestAccess = true
        requestAccess()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        box.stop()
    }

    /// Reports the next code it sees.
    func rearm() {
        didReport = false
        if isConfigured { box.start() }
    }

    func stopSession() { box.stop() }

    private func requestAccess() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            configure()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { granted in
                Task { @MainActor in
                    if granted { self.configure() } else { self.onUnavailable() }
                }
            }
        default:
            onUnavailable()
        }
    }

    private func configure() {
        let session = box.session
        session.beginConfiguration()
        guard let device = AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input)
        else {
            session.commitConfiguration()
            onUnavailable()
            return
        }
        session.addInput(input)
        let output = AVCaptureMetadataOutput()
        guard session.canAddOutput(output) else {
            session.commitConfiguration()
            onUnavailable()
            return
        }
        session.addOutput(output)
        output.setMetadataObjectsDelegate(self, queue: .main)
        if output.availableMetadataObjectTypes.contains(.qr) {
            output.metadataObjectTypes = [.qr]
        }
        session.commitConfiguration()
        isConfigured = true
        box.start()
    }

    func metadataOutput(
        _ output: AVCaptureMetadataOutput,
        didOutput metadataObjects: [AVMetadataObject],
        from connection: AVCaptureConnection
    ) {
        guard !didReport,
              let text = metadataObjects.lazy
                  .compactMap({ ($0 as? AVMetadataMachineReadableCodeObject)?.stringValue }).first
        else { return }
        didReport = true
        box.stop()
        onCode(text)
    }
}
