// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "HostCore",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "HostCore", targets: ["HostCore"])
    ],
    dependencies: [
        .package(url: "https://github.com/stasel/WebRTC", exact: "159.0.0"),
        .package(url: "https://github.com/swhitty/FlyingFox", exact: "0.29.0"),
    ],
    targets: [
        .target(name: "HostCore", dependencies: ["WebRTC", "FlyingFox"]),
        .testTarget(name: "HostCoreTests", dependencies: ["HostCore"]),
    ]
)
