import Foundation

enum Paths {
    /// Tools/spike/Sources/zclack-spike/Paths.swift -> repo root.
    static let repoRoot: URL = {
        var url = URL(filePath: #filePath)
        for _ in 0..<5 { url.deleteLastPathComponent() }
        return url
    }()
    static let modelsRoot = FileManager.default.homeDirectoryForCurrentUser
        .appending(path: "Library/Application Support/zclack-spike")
    /// ZCLACK_FIXTURES names another checkout's Tests/fixtures: recordings are not in git, so a
    /// second worktree has none.
    static let fixtures = ProcessInfo.processInfo.environment["ZCLACK_FIXTURES"].map { URL(filePath: $0) }
        ?? repoRoot.appending(path: "Tests/fixtures")
    static let results = repoRoot.appending(path: "docs/spike/results")
    static let report = repoRoot.appending(path: "docs/spike/report.md")
}

enum SpikeError: Error, CustomStringConvertible {
    case micDenied
    case missingManifest
    case unknownPipeline(String)
    case notAVoiceLabel(String)
    case unreadableManifest(String, String)
    case aiUnavailable(String)

    var description: String {
        switch self {
        case .micDenied: "Microphone permission denied. Allow it for your terminal app in System Settings > Privacy & Security > Microphone."
        case .missingManifest: "Model manifest missing. Run: zclack-spike fetch-models"
        case .notAVoiceLabel(let name): "'\(name)' is not a label. Use voice-02, voice-03 and so on, never a name."
        case .unknownPipeline(let name): "Unknown pipeline '\(name)'. Use A, B, C, C-small or all."
        case .unreadableManifest(let path, let reason): "Cannot read \(path): \(reason). Fix or move it; recording will not start over."
        case .aiUnavailable(let reason): "AI cleanup unavailable: \(reason)"
        }
    }
}
