import FriendFinderKit
import SwiftUI

/// One short line on how the phone is connected right now, built from the status the model
/// already has. Pure, so it can be tried without a screen.
struct ConnectionSummary: Equatable {
    let text: String
    /// Internet works and Bluetooth is usable: nothing to tell, so the pill goes away.
    let isNormal: Bool
    /// The text without the phone count, which changes all the time and is no reason to bring a
    /// hidden pill back.
    let kind: String

    /// `nil` while the engine is not running: the banner says why, and the pill would only repeat it.
    init?(status: FriendFinderStatus) {
        guard status.isRunning else { return nil }
        var parts: [String] = []
        let internet = status.internetReachable
        switch status.bluetooth {
        case .poweredOff:
            parts = internet ? [Strings.pillBluetoothOff] : [Strings.pillNoInternet, Strings.pillBluetoothOff]
        case .unauthorized, .unsupported:
            parts = internet ? [Strings.pillBluetoothMissing] : [Strings.pillNoInternet, Strings.pillBluetoothMissing]
        case .ready:
            parts = internet ? [Strings.pillInternet] : [Strings.pillNoInternet, Strings.pillBluetooth]
        case .unknown:
            // Not known yet, so nothing is claimed about it.
            parts = [internet ? Strings.pillInternet : Strings.pillNoInternet]
        }
        kind = parts.joined(separator: " · ")
        if status.nearbyPhoneCount > 0 { parts.append(Strings.pillAround(status.nearbyPhoneCount)) }
        text = parts.joined(separator: " · ")
        isNormal = internet && (status.bluetooth == .ready || status.bluetooth == .unknown)
    }
}

/// The pill at the top of the map. Shows while something is off, and for 5 seconds after
/// everything is normal again (and at launch); then it hides. It floats under the top banners and
/// does not move the map.
struct StatusPill: View {
    let model: AppModel
    /// True when the pill sits in the layout and pushes what is below it down; false when it
    /// floats over it.
    var takesRoom = false

    /// How long a normal state stays on screen before the pill hides.
    static let normalVisibleSeconds = 5.0

    @State private var isHidden = false

    private var summary: ConnectionSummary? {
        model.status.group == nil ? nil : ConnectionSummary(status: model.status)
    }

    var body: some View {
        Group {
            if let summary, !isHidden {
                HStack(spacing: 6) {
                    Circle()
                        .fill(summary.isNormal ? Color.green : Color.orange)
                        .frame(width: 8, height: 8)
                        .accessibilityHidden(true)
                    Text(summary.text)
                        .font(.caption.weight(.medium))
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(.regularMaterial, in: Capsule())
                .overlay { Capsule().strokeBorder(.primary.opacity(0.08), lineWidth: 0.5) }
                .shadow(color: .black.opacity(0.15), radius: 3, y: 1)
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .padding(.horizontal, 16)
                .padding(.top, 6)
                .padding(.bottom, takesRoom ? 4 : 0)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(Strings.pillLabel): \(summary.text)")
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .animation(.easeInOut(duration: 0.25), value: isHidden)
        .animation(.easeInOut(duration: 0.25), value: summary)
        // A new summary shows the pill again; a normal one hides it after 5 seconds.
        .task(id: summary?.kind) {
            isHidden = false
            guard let summary, summary.isNormal else { return }
            try? await Task.sleep(for: .seconds(Self.normalVisibleSeconds))
            if !Task.isCancelled { isHidden = true }
        }
    }
}
