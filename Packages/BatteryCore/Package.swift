// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "BatteryCore",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "BatteryCore", targets: ["BatteryCore"]),
        .library(name: "BatteryUI", targets: ["BatteryUI"]),
        .executable(name: "btdiag", targets: ["btdiag"]),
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
        .target(name: "BatteryUI", dependencies: ["BatteryCore"]),
        // Renders every UI state to PNG — previews without Xcode.
        .executableTarget(name: "uipreview", dependencies: ["BatteryUI"]),
        .executableTarget(
            name: "btdiag",
            dependencies: ["BatteryCore"]
        ),
        .testTarget(
            name: "BatteryCoreTests",
            dependencies: ["BatteryCore"]
        ),
    ]
)
