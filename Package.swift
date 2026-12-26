// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "ComfuzioMacUpdater",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "UpdaterCore", resources: [.copy("recipes.json")]),
        .executableTarget(name: "MacUpdaterApp", dependencies: ["UpdaterCore"]),
        .executableTarget(name: "updater-cli", dependencies: ["UpdaterCore"], path: "Sources/UpdaterCLI"),
        .testTarget(name: "UpdaterCoreTests", dependencies: ["UpdaterCore"]),
    ]
)
