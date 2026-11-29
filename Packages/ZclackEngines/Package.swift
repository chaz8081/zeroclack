// swift-tools-version: 6.2
import PackageDescription

let core: [Target.Dependency] = [
    .product(name: "ZclackCore", package: "ZclackCore"),
    .product(name: "ZclackAudio", package: "ZclackCore"),
]

let package = Package(
    name: "ZclackEngines",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "AppleSpeechEngine", targets: ["AppleSpeechEngine"]),
        .library(name: "FluidAudioEngine", targets: ["FluidAudioEngine"]),
    ],
    dependencies: [
        .package(path: "../ZclackCore"),
        // Apache-2.0. traits: [] drops the prebuilt NemoTextProcessing binary, TTS and diarizer.
        .package(url: "https://github.com/FluidInference/FluidAudio.git", exact: "0.18.5", traits: []),
    ],
    targets: [
        .target(name: "AppleSpeechEngine", dependencies: core),
        .target(
            name: "FluidAudioEngine",
            dependencies: core + [.product(name: "FluidAudio", package: "FluidAudio")]
        ),
        .testTarget(name: "AppleSpeechEngineTests", dependencies: ["AppleSpeechEngine"] + core),
        .testTarget(name: "FluidAudioEngineTests", dependencies: ["FluidAudioEngine"] + core),
    ]
)
