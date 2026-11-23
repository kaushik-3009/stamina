// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "BatteryCore",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "BatteryCore", targets: ["BatteryCore"]),
        .library(name: "BatteryUI", targets: ["BatteryUI"]),
        .library(name: "ChargeControl", targets: ["ChargeControl"]),
        .executable(name: "batteryhelper", targets: ["batteryhelper"]),
        .library(name: "Licensing", targets: ["Licensing"]),
        .library(name: "StaminaShared", targets: ["StaminaShared"]),
        .executable(name: "btdiag", targets: ["btdiag"]),
        .executable(name: "stamina", targets: ["stamina"]),
    ],
    targets: [
        // Thin C layer: SMC structs must match the kernel's C layout exactly.
        .target(
            name: "CSMC",
            linkerSettings: [.linkedFramework("IOKit")]
        ),
        // Runtime-loaded wrapper over the private libIOReport (CPU/GPU/ANE energy).
        .target(name: "CIOReport"),
        .target(
            name: "BatteryCore",
            dependencies: ["CSMC", "CIOReport"],
            linkerSettings: [.linkedFramework("IOKit"), .linkedFramework("CoreGraphics")]
        ),
        // SwiftUI views + live model. Views are pure functions of DashboardState.
        // Charge-limit policy + helper XPC contract, shared by app and helper.
        .target(name: "ChargeControl", dependencies: ["BatteryCore"]),
        // Privileged launchd daemon (root): enforces the limit via the SMC.
        .executableTarget(name: "batteryhelper", dependencies: ["BatteryCore", "ChargeControl"]),
        // Offline Ed25519 license keys, trial, Pro features.
        .target(name: "Licensing"),
        .executableTarget(name: "licensetool", dependencies: ["Licensing"]),
        // Tiny, dependency-free types shared with the sandboxed widget.
        .target(name: "StaminaShared"),
        .target(name: "BatteryUI", dependencies: ["BatteryCore", "ChargeControl", "Licensing", "StaminaShared"]),
        // Renders every UI state to PNG — previews without Xcode.
        .executableTarget(name: "uipreview", dependencies: ["BatteryUI"]),
        .executableTarget(
            name: "btdiag",
            dependencies: ["BatteryCore", "ChargeControl"]
        ),
        // User-facing command-line tool, shipped inside the app bundle.
        .executableTarget(name: "stamina", dependencies: ["BatteryCore", "ChargeControl"]),
        .testTarget(
            name: "BatteryCoreTests",
            dependencies: ["BatteryCore", "ChargeControl", "Licensing", "StaminaShared"]
        ),
    ]
)
