// swift-tools-version: 6.2

import Foundation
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
        .executable(name: "NotifySender", targets: ["NotifySender"]),
    ],
    targets: [
        .target(name: "ShimsCore", swiftSettings: common),
        .target(name: "ShimsUI", swiftSettings: common),
        .target(name: "RofiFeature", dependencies: ["ShimsCore", "ShimsUI"], swiftSettings: mainActor),
        .target(name: "MenubarFeature", dependencies: ["ShimsCore", "ShimsUI"], swiftSettings: mainActor),
        .target(name: "NotifyFeature", dependencies: ["ShimsCore"], swiftSettings: mainActor),
        .executableTarget(
            name: "DarwinShims",
            dependencies: ["ShimsCore", "RofiFeature", "MenubarFeature", "NotifyFeature"],
            swiftSettings: mainActor
        ),
        .executableTarget(name: "NotifySender", dependencies: ["NotifyFeature"], swiftSettings: mainActor),
        .executableTarget(name: "darwin-shims", dependencies: ["ShimsCore"], swiftSettings: common),
    ]
)

// The Nix package leaves the tests out, so that editing one builds no new app
if FileManager.default.fileExists(atPath: Context.packageDirectory + "/Tests") {
    package.targets += [
        .testTarget(name: "ShimsCoreTests", dependencies: ["ShimsCore"], swiftSettings: common),
        .testTarget(name: "RofiFeatureTests", dependencies: ["RofiFeature"], swiftSettings: mainActor),
        .testTarget(name: "MenubarFeatureTests", dependencies: ["MenubarFeature"], swiftSettings: mainActor),
        .testTarget(name: "NotifyFeatureTests", dependencies: ["NotifyFeature"], swiftSettings: mainActor),
        .testTarget(name: "CLITests", dependencies: ["darwin-shims"], swiftSettings: common),
    ]
}
