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
        .library(name: "AppleIntelligenceEngine", targets: ["AppleIntelligenceEngine"]),
        .library(name: "FluidAudioEngine", targets: ["FluidAudioEngine"]),
        // DEV ONLY: model downloader for developer tools. Never linked into the app.
        .library(name: "FluidModelDownload", targets: ["FluidModelDownload"]),
        .library(name: "WhisperKitEngine", targets: ["WhisperKitEngine"]),
    ],
    dependencies: [
        .package(path: "../ZclackCore"),
        // Apache-2.0. traits: [] drops the prebuilt NemoTextProcessing binary, TTS and diarizer.
        .package(url: "https://github.com/FluidInference/FluidAudio.git", exact: "0.18.7", traits: []),
        // MIT.
        .package(url: "https://github.com/argmaxinc/argmax-oss-swift.git", exact: "1.1.1"),
    ],
    targets: [
        .target(name: "AppleSpeechEngine", dependencies: core),
        // Apple Intelligence on-device model (FoundationModels, an Apple system framework). ADR-010.
        .target(name: "AppleIntelligenceEngine", dependencies: core),
        .target(
            name: "FluidAudioEngine",
            dependencies: core + [.product(name: "FluidAudio", package: "FluidAudio")]
        ),
        .target(
            name: "FluidModelDownload",
            dependencies: ["FluidAudioEngine", .product(name: "FluidAudio", package: "FluidAudio")]
        ),
        .target(
            name: "WhisperKitEngine",
            dependencies: core + [.product(name: "WhisperKit", package: "argmax-oss-swift")]
        ),
        .testTarget(name: "AppleSpeechEngineTests", dependencies: ["AppleSpeechEngine"] + core),
        .testTarget(name: "AppleIntelligenceEngineTests", dependencies: ["AppleIntelligenceEngine"] + core),
        .testTarget(name: "FluidAudioEngineTests", dependencies: ["FluidAudioEngine"] + core),
        .testTarget(name: "WhisperKitEngineTests", dependencies: ["WhisperKitEngine"] + core),
    ]
)
