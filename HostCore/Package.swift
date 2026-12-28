// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "HostCore",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "HostCore", targets: ["HostCore"])
    ],
    targets: [
        .target(name: "HostCore"),
        .testTarget(name: "HostCoreTests", dependencies: ["HostCore"]),
    ]
)
