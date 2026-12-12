import FriendFinderKit
import SwiftUI

/// The thing that currently stops the app from finding friends, most important first.
enum Blocker: Equatable {
    case bluetoothUnauthorized
    case bluetoothOff
    case locationDenied
    case notRunning

    /// `nil` when nothing blocks. `notRunning` is not reported while a start is in flight.
    init?(status: FriendFinderStatus, isStarting: Bool) {
        if status.bluetooth == .unauthorized {
            self = .bluetoothUnauthorized
        } else if status.bluetooth == .poweredOff {
            self = .bluetoothOff
        } else if status.location == .denied {
            self = .locationDenied
        } else if !status.isRunning && !isStarting {
            self = .notRunning
        } else {
            return nil
        }
    }

    var message: String {
        switch self {
        case .bluetoothUnauthorized: Strings.bannerBluetoothUnauthorized
        case .bluetoothOff: Strings.bannerBluetoothOff
        case .locationDenied: Strings.bannerLocationDenied
        case .notRunning: Strings.bannerNotRunning
        }
    }
}

extension AppModel {
    /// The blocker to show, only while in a group.
    var blocker: Blocker? {
        status.group == nil ? nil : Blocker(status: status, isStarting: isStarting)
    }
}

/// Persistent banner at the top of the main screens. Shows nothing when all is well.
struct ConnectionBanner: View {
    let model: AppModel

    var body: some View {
        if let blocker = model.blocker {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(blocker.message)
                    .font(.subheadline)
                    .frame(maxWidth: .infinity, alignment: .leading)
                switch blocker {
                case .bluetoothUnauthorized, .locationDenied:
                    Button(Strings.openSettings) { SystemSettings.open() }
                case .notRunning:
                    Button(Strings.tryAgain) { model.start() }
                case .bluetoothOff:
                    EmptyView()
                }
            }
            .buttonStyle(.bordered)
            .padding(.horizontal)
            .padding(.vertical, 10)
            .background(.orange.opacity(0.25))
            // Opaque enough to read over map imagery.
            .background(.regularMaterial)
            .accessibilityElement(children: .contain)
        }
    }
}

extension View {
    /// Pins the connection banner above the view, inside the safe area.
    func connectionBanner(_ model: AppModel) -> some View {
        safeAreaInset(edge: .top, spacing: 0) { ConnectionBanner(model: model) }
    }
}

#Preview("Bluetooth oprit") {
    MapScreen(model: AppModel(finder: DemoFriendFinder(name: "Mihai", inGroup: true) { $0.bluetooth = .poweredOff }))
}

#Preview("Fără permisiune Bluetooth") {
    MapScreen(model: AppModel(finder: DemoFriendFinder(name: "Mihai", inGroup: true) { $0.bluetooth = .unauthorized }))
}

#Preview("Locație refuzată") {
    MapScreen(model: AppModel(finder: DemoFriendFinder(name: "Mihai", inGroup: true) { $0.location = .denied }))
}

#Preview("Nepornit") {
    MapScreen(model: AppModel(finder: DemoFriendFinder(name: "Mihai", inGroup: true) { $0.isRunning = false }))
}
