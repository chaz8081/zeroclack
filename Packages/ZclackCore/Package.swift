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
        // Fakes that both core test targets use. Not part of a product, so never in the app.
        .target(name: "ZclackCoreTestSupport", dependencies: ["ZclackCore"], path: "Tests/ZclackCoreTestSupport"),
        .testTarget(name: "ZclackCoreTests", dependencies: ["ZclackCore", "ZclackCoreTestSupport"]),
        // Tests whose result depends on how fast or how busy the Mac is. Tools/ci/run-all.sh runs them alone.
        .testTarget(name: "ZclackCoreTimingTests", dependencies: ["ZclackCore", "ZclackCoreTestSupport"]),
        .testTarget(name: "ZclackAudioTests", dependencies: ["ZclackAudio"]),
    ]
)
