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
        .library(name: "FriendFinderKit", targets: ["FriendFinderKit"]),
        // Demo only: the host app links FriendFinderKit alone and supplies its own transport.
        .library(name: "FriendFinderNostr", targets: ["FriendFinderNostr"])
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
        ),
        // Vendored bitcoin-core/secp256k1 v0.7.1 (MIT), built as in Bitchat's
        // localPackages/BitSecp256k1/Package.swift. Check with scripts/verify-secp256k1.sh.
        .target(
            name: "CLibSecp256k1",
            exclude: [
                "COPYING"
            ],
            sources: [
                "secp256k1_wrapper.c",
                "src/precomputed_ecmult.c",
                "src/precomputed_ecmult_gen.c"
            ],
            publicHeadersPath: "include",
            cSettings: [
                .define("ECMULT_WINDOW_SIZE", to: "8"),
                .define("COMB_BLOCKS", to: "2"),
                .define("COMB_TEETH", to: "5"),
                .define("ENABLE_MODULE_EXTRAKEYS"),
                .define("ENABLE_MODULE_SCHNORRSIG"),
                .define("ENABLE_MODULE_ECDH"),
                .unsafeFlags(["-O3"], .when(configuration: .release))
            ]
        ),
        .target(
            name: "FriendFinderNostr",
            dependencies: ["FriendFinderKit", "CLibSecp256k1"],
            swiftSettings: [
                .enableExperimentalFeature("StrictConcurrency")
            ]
        ),
        .testTarget(
            name: "FriendFinderNostrTests",
            dependencies: ["FriendFinderNostr"],
            swiftSettings: [
                .enableExperimentalFeature("StrictConcurrency")
            ]
        )
    ],
    cLanguageStandard: .c89
)

// Our own backend over HTTP (docs: HTTP API version 1). Depends on FriendFinderKit only.
package.products.append(.library(name: "FriendFinderHTTP", targets: ["FriendFinderHTTP"]))
package.targets += [
    .target(
        name: "FriendFinderHTTP",
        dependencies: ["FriendFinderKit"],
        swiftSettings: [
            .enableExperimentalFeature("StrictConcurrency")
        ]
    ),
    .testTarget(
        name: "FriendFinderHTTPTests",
        dependencies: ["FriendFinderHTTP"],
        swiftSettings: [
            .enableExperimentalFeature("StrictConcurrency")
        ]
    )
]
