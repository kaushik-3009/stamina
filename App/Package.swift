// swift-tools-version: 6.0
// SwiftPM build of the menu bar app — `make app` wraps the binary into a .app
// bundle. Lighter than xcodebuild; the XcodeGen project (project.yml) builds the
// same sources for signing / notarization / profiling.
import PackageDescription

let package = Package(
    name: "BatteryToolkitApp",
    platforms: [.macOS(.v15)],
    dependencies: [.package(path: "../Packages/BatteryCore")],
    targets: [
        .executableTarget(
            name: "BatteryToolkit",
            dependencies: [.product(name: "BatteryUI", package: "BatteryCore")],
            path: "Sources"
        ),
    ]
)
