import FriendFinderKit
import SwiftUI
import UIKit

/// Toolbar button that presents the diagnostics screen in a sheet.
struct DiagnosticsButton: View {
    @Bindable var model: AppModel

    var body: some View {
        Button {
            model.showsDiagnostics = true
        } label: {
            Image(systemName: "stethoscope")
        }
        .accessibilityLabel(Strings.diagnosticsOpen)
        .diagnosticsSheet(model)
    }
}

extension View {
    /// Presents the diagnostics screen while `model.showsDiagnostics` is set.
    func diagnosticsSheet(_ model: AppModel) -> some View {
        sheet(isPresented: Binding(get: { model.showsDiagnostics }, set: { model.showsDiagnostics = $0 })) {
            NavigationStack {
                DiagnosticsScreen(status: model.status, diagnostics: model.diagnostics)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button(Strings.done) { model.showsDiagnostics = false }
                        }
                    }
            }
        }
    }
}

struct DiagnosticsScreen: View {
    let status: FriendFinderStatus
    let diagnostics: Diagnostics

    var body: some View {
        List {
            stateSection
            linksSection
            countersSection
            activitySection
            logSection
            VenueCreditSection()
        }
        .navigationTitle(Strings.diagnosticsTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button(Strings.diagnosticsCopy) {
                    UIPasteboard.general.string = report
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                ShareLink(item: report) {
                    Image(systemName: "square.and.arrow.up")
                }
                .accessibilityLabel(Strings.diagnosticsShare)
            }
        }
    }

    private var report: String {
        DiagnosticsReport.text(status: status, diagnostics: diagnostics, now: Date())
    }

    private var stateSection: some View {
        Section(Strings.diagSectionState) {
            row(Strings.diagRunning, Strings.yesNo(status.isRunning))
            row(Strings.diagBluetooth, Strings.diagBluetoothStatus(status.bluetooth))
            row(Strings.diagLocation, Strings.diagLocationStatus(status.location))
            row(Strings.diagInternet, Strings.yesNo(status.internetReachable))
            row(Strings.diagOpenLinks, "\(status.nearbyLinkCount)")
            row(Strings.diagSharing, status.isSharing ? Strings.diagSharingOn : Strings.diagSharingPaused)
            if let group = status.group {
                row(Strings.diagGroupTag, group.tag.description, monospaced: true)
                row(Strings.diagMyID, group.myID.description, monospaced: true)
            }
        }
    }

    private var linksSection: some View {
        Section(Strings.diagSectionLinks) {
            if diagnostics.links.isEmpty {
                Text(Strings.diagLinksEmpty).foregroundStyle(.secondary)
            }
            ForEach(diagnostics.links) { link in
                VStack(alignment: .leading, spacing: 2) {
                    Text(link.role == .central ? Strings.diagCentral : Strings.diagPeripheral)
                        .font(.headline)
                    Text(Strings.diagLink(rssi: link.rssi, writeLimit: link.writeLimit))
                        .font(.subheadline)
                    Text(link.neighbourSession.map { String($0.prefix(8)) } ?? Strings.diagNoHello)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    private var countersSection: some View {
        Section(Strings.diagSectionCounters) {
            row(Strings.diagSent, "\(diagnostics.framesSent)")
            row(Strings.diagReceived, "\(diagnostics.framesReceived)")
            row(Strings.diagRelayed, "\(diagnostics.framesRelayed)")
            row(Strings.diagDropped, "\(diagnostics.framesDropped)")
        }
    }

    private var activitySection: some View {
        Section(Strings.diagSectionActivity) {
            TimelineView(.periodic(from: .now, by: 1)) { timeline in
                VStack(spacing: 8) {
                    row(Strings.diagLastBluetooth, Strings.diagAge(of: diagnostics.lastBluetoothFrameAt, now: timeline.date))
                    row(Strings.diagLastPacket, Strings.diagAge(of: diagnostics.lastInternetPacketAt, now: timeline.date))
                    row(Strings.diagLastPublish, Strings.diagAge(of: diagnostics.lastInternetPublishAt, now: timeline.date))
                }
            }
            if let error = diagnostics.lastInternetError {
                VStack(alignment: .leading, spacing: 2) {
                    Text(Strings.diagLastError).font(.subheadline).foregroundStyle(.secondary)
                    Text(error).foregroundStyle(.red).textSelection(.enabled)
                }
            }
        }
    }

    private var logSection: some View {
        Section(Strings.diagSectionLog) {
            if diagnostics.recentLog.isEmpty {
                Text(Strings.diagLogEmpty).foregroundStyle(.secondary)
            } else {
                Text(diagnostics.recentLog.joined(separator: "\n"))
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
            }
        }
    }

    private func row(_ title: String, _ value: String, monospaced: Bool = false) -> some View {
        LabeledContent(title) {
            Text(value).font(monospaced ? .body.monospaced() : .body)
        }
    }
}

#Preview("Plin") {
    NavigationStack {
        DiagnosticsScreen(
            status: FriendFinderStatus(
                isRunning: true, bluetooth: .ready, location: .whenInUse, internetReachable: true,
                nearbyLinkCount: 2, isSharing: true, displayName: "Mihai",
                group: GroupSummary(tag: GroupTag(rawValue: 0xF00D), myID: FriendID(rawValue: 0xC3))
            ),
            diagnostics: Diagnostics(
                links: [
                    .init(id: "a", role: .central, rssi: -60, writeLimit: 182, neighbourSession: "a1b2c3d4e5f60718"),
                    .init(id: "b", role: .peripheral, rssi: -81, writeLimit: 20),
                ],
                framesSent: 120, framesReceived: 80, framesRelayed: 24, framesDropped: 3,
                lastBluetoothFrameAt: Date().addingTimeInterval(-3),
                lastInternetPacketAt: Date().addingTimeInterval(-20),
                lastInternetError: "timeout",
                recentLog: ["ble: link opened", "net: publish ok"]
            )
        )
    }
}

#Preview("Gol") {
    NavigationStack {
        DiagnosticsScreen(status: FriendFinderStatus(), diagnostics: Diagnostics())
    }
}

#Preview("Demo") {
    DiagnosticsButton(model: AppModel(finder: DemoFriendFinder(name: "Mihai", inGroup: true)))
}
