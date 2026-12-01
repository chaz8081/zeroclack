// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "ZclackSpike",
    platforms: [.macOS(.v26)],
    dependencies: [
        .package(path: "../../Packages/ZclackCore"),
        .package(path: "../../Packages/ZclackEngines"),
    ],
    targets: [
        .executableTarget(
            name: "zclack-spike",
            dependencies: [
                .product(name: "ZclackCore", package: "ZclackCore"),
                .product(name: "ZclackAudio", package: "ZclackCore"),
                .product(name: "AppleIntelligenceEngine", package: "ZclackEngines"),
                .product(name: "AppleSpeechEngine", package: "ZclackEngines"),
                .product(name: "FluidAudioEngine", package: "ZclackEngines"),
                .product(name: "FluidModelDownload", package: "ZclackEngines"),
                .product(name: "WhisperKitEngine", package: "ZclackEngines"),
            ],
            linkerSettings: [
                .unsafeFlags(["-Xlinker", "-sectcreate", "-Xlinker", "__TEXT",
                              "-Xlinker", "__info_plist", "-Xlinker", "Info.plist"]),
            ]
        ),
    ],
    swiftLanguageModes: [.v5]
)
