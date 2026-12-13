// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "HavusCore",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "HavusCore", targets: ["HavusCore"])
    ],
    targets: [
        .target(name: "HavusCore"),
        .testTarget(name: "HavusCoreTests", dependencies: ["HavusCore"]),
    ]
)
