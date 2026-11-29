// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "ZclackCore",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "ZclackCore", targets: ["ZclackCore"]),
        .library(name: "ZclackAudio", targets: ["ZclackAudio"]),
    ],
    targets: [
        .target(name: "ZclackCore"),
        .target(name: "ZclackAudio", dependencies: ["ZclackCore"]),
        .testTarget(name: "ZclackCoreTests", dependencies: ["ZclackCore"]),
        .testTarget(name: "ZclackAudioTests", dependencies: ["ZclackAudio"]),
    ]
)
