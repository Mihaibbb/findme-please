import FriendFinderKit
import Foundation
import UIKit

/// Builds the plain-text report a tester sends to the developer. ASCII keys in English so it can
/// be searched with grep. It never contains coordinates: the package API does not expose any here.
enum DiagnosticsReport {
    @MainActor
    static func text(status: FriendFinderStatus, diagnostics: Diagnostics, now: Date) -> String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        let device = UIDevice.current

        var lines: [String] = []
        func add(_ key: String, _ value: String) { lines.append("\(key): \(value)") }
        func date(_ value: Date?) -> String { value.map(iso) ?? "never" }

        lines.append("== report ==")
        add("generated_at", iso(now))
        add("app_version", version)
        add("app_build", build)
        add("device_model", device.model)
        add("ios_version", device.systemVersion)

        lines.append("== state ==")
        add("running", "\(status.isRunning)")
        add("bluetooth", name(status.bluetooth))
        add("location_permission", name(status.location))
        add("internet_reachable", "\(status.internetReachable)")
        add("open_links", "\(status.nearbyLinkCount)")
        add("sharing", status.isSharing ? "on" : "paused")
        add("sharing_resumes_at", date(status.sharingResumesAt))
        if let group = status.group {
            add("group_tag", group.tag.description)
            add("member_id", group.myID.description)
        } else {
            add("group", "none")
        }

        lines.append("== links ==")
        add("link_count", "\(diagnostics.links.count)")
        for (index, link) in diagnostics.links.enumerated() {
            let role = link.role == .central ? "central" : "peripheral"
            let rssi = link.rssi.map { "\($0)" } ?? "unknown"
            let limit = link.writeLimit.map { "\($0)" } ?? "unknown"
            let session = link.neighbourSession ?? "no_hello"
            add("link_\(index + 1)", "id=\(link.id) role=\(role) rssi_dbm=\(rssi) write_limit_bytes=\(limit) neighbour_session=\(session)")
        }

        lines.append("== counters ==")
        add("frames_sent", "\(diagnostics.framesSent)")
        add("frames_received", "\(diagnostics.framesReceived)")
        add("frames_relayed", "\(diagnostics.framesRelayed)")
        add("frames_dropped", "\(diagnostics.framesDropped)")

        lines.append("== last_activity ==")
        add("last_bluetooth_frame_at", date(diagnostics.lastBluetoothFrameAt))
        add("last_internet_packet_at", date(diagnostics.lastInternetPacketAt))
        add("last_internet_publish_at", date(diagnostics.lastInternetPublishAt))
        add("last_internet_error", diagnostics.lastInternetError ?? "none")

        lines.append("== log (oldest first) ==")
        lines.append(contentsOf: diagnostics.recentLog)
        return lines.joined(separator: "\n") + "\n"
    }

    private static func iso(_ date: Date) -> String {
        date.formatted(.iso8601)
    }

    private static func name(_ status: BluetoothStatus) -> String {
        switch status {
        case .unknown: "unknown"
        case .unsupported: "unsupported"
        case .unauthorized: "unauthorized"
        case .poweredOff: "powered_off"
        case .ready: "ready"
        }
    }

    private static func name(_ permission: LocationPermission) -> String {
        switch permission {
        case .notDetermined: "not_determined"
        case .denied: "denied"
        case .whenInUse: "when_in_use"
        case .always: "always"
        }
    }
}
