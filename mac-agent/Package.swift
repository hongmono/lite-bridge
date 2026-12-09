// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "LiteBridge",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "LiteBridgeCore"),
        .executableTarget(name: "LiteBridge", dependencies: ["LiteBridgeCore"]),
        .executableTarget(name: "CoreChecks", dependencies: ["LiteBridgeCore"]),
    ]
)
