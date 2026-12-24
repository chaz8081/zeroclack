import AppleSpeechEngine
import FluidAudioEngine
import Foundation
import WhisperKitEngine
import ZclackCore

enum PipelineID: String, CaseIterable {
    // swift-format-ignore: AlwaysUseLowerCamelCase
    case A, B, C
    case cSmall = "C-small"

    static func parse(_ value: String) throws -> [PipelineID] {
        if value == "all" { return allCases }
        return try value.split(separator: ",").map { name in
            guard let id = PipelineID(rawValue: String(name)) else { throw SpikeError.unknownPipeline(String(name)) }
            return id
        }
    }
}

/// `minSilence`: Silero's minimum silence for pipeline B (nil: `SileroUtteranceDetector.defaultMinSilence`).
func makePipeline(_ id: PipelineID, minSilence: TimeInterval? = nil) throws -> any StreamingRecognizer {
    switch id {
    case .A:
        return AppleStreamingRecognizer()
    case .B:
        return TwoPassPipeline(
            pass1: AppleStreamingRecognizer(),
            detector: SileroUtteranceDetector(
                modelRoot: Paths.modelsRoot, minSilence: minSilence ?? SileroUtteranceDetector.defaultMinSilence),
            pass2: ParakeetSegmentRecognizer(modelRoot: Paths.modelsRoot)
        )
    case .C, .cSmall:
        let manifest = try ModelManifest.load()
        return WhisperLocalAgreementRecognizer(
            modelFolder: URL(filePath: id == .C ? manifest.whisperTurbo : manifest.whisperSmall),
            tokenizerFolder: URL(filePath: manifest.whisperTokenizers)
        )
    }
}

/// On-disk size of a pipeline's models, as shown in the report.
struct ModelSize: Codable {
    /// Third-party model bytes in MB; nil for A (OS-managed only) or when it could not be measured.
    var megabytes: Double?
    /// "OS-managed" (A), "<N> + OS" (B: Parakeet + Silero plus Apple's OS-managed assets),
    /// "<N>" (C), or "?" when the manifest or a model folder could not be read.
    var label: String
}

func modelSize(_ id: PipelineID) -> ModelSize {
    if id == .A { return ModelSize(megabytes: nil, label: "OS-managed") }
    let unknown = ModelSize(megabytes: nil, label: id == .B ? "? + OS" : "?")
    guard let manifest = try? ModelManifest.load() else { return unknown }
    let folders: [String] = switch id {
    case .A: []
    case .B: [manifest.parakeet, manifest.vad]
    case .C: [manifest.whisperTurbo]
    case .cSmall: [manifest.whisperSmall]
    }
    guard let megabytes = directorySizeMB(folders) else { return unknown }
    let number = String(format: "%.0f", megabytes)
    return ModelSize(megabytes: megabytes, label: id == .B ? "\(number) + OS" : number)
}

/// Allocated size of the given folders, following symlinks, skipping `.cache` folders (download
/// metadata), and counting each file once even if reachable by several paths. nil if a folder is missing.
func directorySizeMB(_ paths: [String]) -> Double? {
    let keys: Set<URLResourceKey> = [.totalFileAllocatedSizeKey, .fileResourceIdentifierKey, .isDirectoryKey, .isSymbolicLinkKey]
    var seen = Set<NSObject>()
    var bytes = 0

    /// Counts a file or walks a directory, once per underlying file system object.
    func visit(_ url: URL) {
        let target = url.resolvingSymlinksInPath()
        guard target.lastPathComponent != ".cache",
              let values = try? target.resourceValues(forKeys: keys) else { return }
        if let id = values.fileResourceIdentifier as? NSObject, !seen.insert(id).inserted { return }
        guard values.isDirectory == true else {
            bytes += values.totalFileAllocatedSize ?? 0
            return
        }
        let children = (try? FileManager.default.contentsOfDirectory(at: target, includingPropertiesForKeys: Array(keys))) ?? []
        for child in children { visit(child) }
    }

    for path in paths {
        var isDirectory: ObjCBool = false
        let root = URL(filePath: path).resolvingSymlinksInPath()
        guard FileManager.default.fileExists(atPath: root.path, isDirectory: &isDirectory), isDirectory.boolValue else { return nil }
        visit(root)
    }
    return Double(bytes) / 1_048_576
}
