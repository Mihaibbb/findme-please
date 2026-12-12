import Foundation

/// Builds the `FriendFinder` a host app uses.
public enum FriendFinderFactory {
    /// Creates the finder with the real Bluetooth, location and Keychain back ends.
    ///
    /// Call this once, synchronously, from `application(_:didFinishLaunchingWithOptions:)`,
    /// and keep the result for the life of the process. iOS relaunches the app in the
    /// background for Bluetooth state restoration, and the finder must exist by then:
    /// when it was running in a group before, it resumes inside this call, without
    /// asking for any permission.
    ///
    /// - Parameters:
    ///   - configuration: Send cadence, freshness thresholds and the Keychain service name.
    ///   - internet: Where packets travel when there is signal. `nil` means Bluetooth only.
    public static func make(
        configuration: FriendFinderConfiguration = FriendFinderConfiguration(),
        internet: (any InternetTransport)? = nil
    ) -> any FriendFinder {
        let environment = SystemAppEnvironment()
        let bluetoothQueue = DispatchQueue(label: "app.findme.FriendFinderKit.bluetooth", qos: .userInitiated)
        let link = CoreBluetoothLinkLayer(
            roles: [
                BLECentralRole(queue: bluetoothQueue),
                BLEPeripheralRole(queue: bluetoothQueue)
            ],
            queue: bluetoothQueue,
            environment: environment
        )
        let timerQueue = DispatchQueue(label: "app.findme.FriendFinderKit.timers", qos: .utility)
        return FriendFinderEngine(
            configuration: configuration,
            dependencies: FriendFinderEngine.Dependencies(
                link: link,
                location: CoreLocationSource(),
                store: KeychainGroupStore(service: configuration.keychainService, environment: environment),
                environment: environment,
                clock: SystemWallClock(),
                scheduler: DispatchMeshScheduler(queue: timerQueue),
                internet: internet
            )
        )
    }
}
