// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "Lightwing",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "Lightwing"),
        .testTarget(name: "LightwingTests", dependencies: ["Lightwing"])
    ]
)
