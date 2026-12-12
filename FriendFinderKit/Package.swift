// swift-tools-version: 5.10

import PackageDescription

// macOS is listed only so the unit tests can run on a Mac; the product ships for iOS.
let package = Package(
    name: "FriendFinderKit",
    platforms: [
        .iOS(.v17),
        .macOS(.v14)
    ],
    products: [
        .library(name: "FriendFinderKit", targets: ["FriendFinderKit"])
    ],
    targets: [
        .target(
            name: "FriendFinderKit",
            swiftSettings: [
                .enableExperimentalFeature("StrictConcurrency")
            ]
        ),
        .testTarget(
            name: "FriendFinderKitTests",
            dependencies: ["FriendFinderKit"],
            swiftSettings: [
                .enableExperimentalFeature("StrictConcurrency")
            ]
        )
    ]
)
