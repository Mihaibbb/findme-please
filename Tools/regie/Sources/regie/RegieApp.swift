import AppKit
import RegieCore
import SwiftUI

/// The Regie: one window, started from Terminal with `swift run regie`.
@main
struct RegieApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        Window(Strings.windowTitle, id: "regie") {
            ContentView(session: appDelegate.session)
                .frame(minWidth: 1280, minHeight: 820)
        }
        .defaultSize(width: 1440, height: 900)
        // The mesh background runs up under the traffic lights; RunningView leaves room for them.
        .windowStyle(.hiddenTitleBar)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let session = Session()
    private var signalSources: [DispatchSourceSignal] = []

    func applicationWillFinishLaunching(_ notification: Notification) {
        // An unbundled executable starts as a background process: without this its window
        // would not come to the front and would not take keyboard input.
        NSApplication.shared.setActivationPolicy(.regular)
        if ProcessInfo.processInfo.environment["REGIE_SNAPSHOT"] != nil {
            // Rendered off screen, translucent fills come out opaque in dark mode and hide the
            // text on them: a snapshot run is drawn in light mode from the start.
            NSApplication.shared.appearance = NSAppearance(named: .aqua)
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApplication.shared.activate(ignoringOtherApps: true)
        NSApplication.shared.windows.first?.makeKeyAndOrderFront(nil)
        // Ctrl-C or SIGTERM in Terminal quit the app the normal way, so the engine is stopped.
        for signalNumber in [SIGINT, SIGTERM] {
            signal(signalNumber, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: signalNumber, queue: .main)
            source.setEventHandler { NSApplication.shared.terminate(nil) }
            source.resume()
            signalSources.append(source)
        }
        scheduleSnapshotIfRequested()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    func applicationWillTerminate(_ notification: Notification) {
        session.shutdown()
        Session.log("stopped")
    }

    /// For the README's screenshots only, where Terminal has no screen-recording permission:
    /// REGIE_SNAPSHOT=<file.png> renders the window's own content into that file after
    /// REGIE_SNAPSHOT_DELAY seconds (default 8), then closes the window as a person would.
    /// The window never shows a code or a key, so neither does the file.
    private func scheduleSnapshotIfRequested() {
        let environment = ProcessInfo.processInfo.environment
        guard let path = environment["REGIE_SNAPSHOT"], !path.isEmpty else { return }
        let delay = environment["REGIE_SNAPSHOT_DELAY"].flatMap(Double.init) ?? 8
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            guard let window = NSApplication.shared.windows.first(where: { $0.isVisible }),
                  let view = window.contentView,
                  let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
                Session.log("snapshot failed: no window")
                return
            }
            view.cacheDisplay(in: view.bounds, to: bitmap)
            // The content has no background of its own: put the window's colour under it.
            let image = NSImage(size: view.bounds.size)
            image.lockFocus()
            window.effectiveAppearance.performAsCurrentDrawingAppearance {
                NSColor.windowBackgroundColor.setFill()
                NSRect(origin: .zero, size: view.bounds.size).fill()
            }
            bitmap.draw(in: NSRect(origin: .zero, size: view.bounds.size))
            image.unlockFocus()
            if let tiff = image.tiffRepresentation,
               let data = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]),
               (try? data.write(to: URL(fileURLWithPath: path))) != nil {
                Session.log("snapshot written")
            } else {
                Session.log("snapshot failed: could not write")
            }
            window.performClose(nil)
        }
    }
}
