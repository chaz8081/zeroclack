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
    ],
    dependencies: [
        .package(path: "../ZclackCore"),
    ],
    targets: [
        .target(name: "AppleSpeechEngine", dependencies: core),
        .testTarget(name: "AppleSpeechEngineTests", dependencies: ["AppleSpeechEngine"] + core),
    ]
)
