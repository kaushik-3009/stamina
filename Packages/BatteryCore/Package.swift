// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "BatteryCore",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "BatteryCore", targets: ["BatteryCore"]),
        .executable(name: "btdiag", targets: ["btdiag"]),
    ],
    targets: [
        // Thin C layer: SMC structs must match the kernel's C layout exactly.
        .target(
            name: "CSMC",
            linkerSettings: [.linkedFramework("IOKit")]
        ),
        .target(
            name: "BatteryCore",
            dependencies: ["CSMC"],
            linkerSettings: [.linkedFramework("IOKit")]
        ),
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
