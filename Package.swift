// swift-tools-version: 6.2

import PackageDescription

/// What Xcode calls "approachable concurrency", plus explicit member imports.
let common: [SwiftSetting] = [
    .swiftLanguageMode(.v5),
    .enableUpcomingFeature("DisableOutwardActorInference"),
    .enableUpcomingFeature("GlobalActorIsolatedTypesUsability"),
    .enableUpcomingFeature("InferIsolatedConformances"),
    .enableUpcomingFeature("InferSendableFromCaptures"),
    .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
    .enableUpcomingFeature("MemberImportVisibility"),
]

/// UI code runs on the main actor unless it says otherwise.
let mainActor = common + [.defaultIsolation(MainActor.self)]

let package = Package(
    name: "DarwinShims",
    platforms: [.macOS("27.0")],
    products: [
        .executable(name: "DarwinShims", targets: ["DarwinShims"]),
        .executable(name: "darwin-shims", targets: ["darwin-shims"]),
    ],
    targets: [
        .target(name: "ShimsCore", swiftSettings: common),
        .target(name: "ShimsUI", swiftSettings: common),
        .target(name: "RofiFeature", dependencies: ["ShimsCore", "ShimsUI"], swiftSettings: mainActor),
        .target(name: "MenubarFeature", dependencies: ["ShimsCore", "ShimsUI"], swiftSettings: mainActor),
        .executableTarget(
            name: "DarwinShims",
            dependencies: ["ShimsCore", "RofiFeature", "MenubarFeature"],
            swiftSettings: mainActor
        ),
        .executableTarget(name: "darwin-shims", dependencies: ["ShimsCore"], swiftSettings: common),
        .testTarget(name: "ShimsCoreTests", dependencies: ["ShimsCore"], swiftSettings: common),
        .testTarget(name: "RofiFeatureTests", dependencies: ["RofiFeature"], swiftSettings: mainActor),
        .testTarget(name: "MenubarFeatureTests", dependencies: ["MenubarFeature"], swiftSettings: mainActor),
        .testTarget(name: "CLITests", dependencies: ["darwin-shims"], swiftSettings: common),
    ]
)
