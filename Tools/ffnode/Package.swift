// swift-tools-version: 5.10

import PackageDescription

// A macOS test node that runs the real FriendFinderKit engine and Bluetooth link layer.
// Test tool only: not part of the product. Build it in debug: it uses @testable import.
let package = Package(
    name: "ffnode",
    platforms: [
        .macOS(.v14)
    ],
    dependencies: [
        .package(path: "../../FriendFinderKit")
    ],
    targets: [
        .executableTarget(
            name: "ffnode",
            dependencies: [
                .product(name: "FriendFinderKit", package: "FriendFinderKit"),
                .product(name: "FriendFinderNostr", package: "FriendFinderKit"),
                .product(name: "FriendFinderHTTP", package: "FriendFinderKit")
            ],
            swiftSettings: [
                .enableExperimentalFeature("StrictConcurrency")
            ]
        )
    ]
)
