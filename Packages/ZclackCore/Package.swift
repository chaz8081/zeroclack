// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "ZclackCore",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "ZclackCore", targets: ["ZclackCore"]),
    ],
    targets: [
        .target(name: "ZclackCore"),
        .testTarget(name: "ZclackCoreTests", dependencies: ["ZclackCore"]),
    ]
)
