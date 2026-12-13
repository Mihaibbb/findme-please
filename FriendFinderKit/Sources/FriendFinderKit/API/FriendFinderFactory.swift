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
    ///   - crowd: Part of the crowd feature: where crowd reports go and counts come from
    ///     (for example `HTTPCrowdService`). `nil` means no crowd counts:
    ///     `FriendFinderStatus.crowdAvailable` is false and `crowd` stays empty.
    ///   - venue: Places, announcements through the backend and organizer statistics (for
    ///     example `HTTPVenueService`). `nil` means no places and no statistics:
    ///     `FriendFinderStatus.venueAvailable` is false; announcements still travel over Bluetooth.
    public static func make(
        configuration: FriendFinderConfiguration = FriendFinderConfiguration(),
        internet: (any InternetTransport)? = nil,
        crowd: (any CrowdService)? = nil,
        venue: (any VenueService)? = nil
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
                internet: internet,
                crowd: crowd,
                venue: venue,
                dropClockSync: true
            )
        )
    }
}
