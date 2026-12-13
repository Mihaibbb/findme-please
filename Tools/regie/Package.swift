// swift-tools-version: 5.10

import PackageDescription

// "Regie": the organizer's macOS dashboard for the demo. It runs the real FriendFinderKit
// engine and Bluetooth link layer on this Mac, as Tools/ffnode does, and sends signed
// announcements. Demo tool only: not part of the product. Build it in debug: the app target
// uses @testable import, like ffnode.
let package = Package(
    name: "regie",
    platforms: [
        .macOS(.v14)
    ],
    dependencies: [
        .package(path: "../../FriendFinderKit")
    ],
    targets: [
        // Pure Swift: the demo programme, the programme-change line, the UI strings and the organizer's
        // numbers (data model, privacy rule, coherence checks, CSV, simulated campaign counters).
        .target(
            name: "RegieCore",
            // The demo data sets written by backend/tools/generate-demo-data.js.
            resources: [.copy("Resources")],
            swiftSettings: [
                .enableExperimentalFeature("StrictConcurrency")
            ]
        ),
        .executableTarget(
            name: "regie",
            dependencies: [
                "RegieCore",
                .product(name: "FriendFinderKit", package: "FriendFinderKit")
            ],
            // Montserrat Black and ExtraBold (SIL OFL, Fonts/OFL.txt), the same files and roles as the phone app.
            resources: [.copy("Fonts")],
            swiftSettings: [
                .enableExperimentalFeature("StrictConcurrency")
            ]
        ),
        .testTarget(
            name: "RegieCoreTests",
            dependencies: ["RegieCore"],
            swiftSettings: [
                .enableExperimentalFeature("StrictConcurrency")
            ]
        )
    ]
)
