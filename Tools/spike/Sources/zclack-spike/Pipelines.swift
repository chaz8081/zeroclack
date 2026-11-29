import AppleSpeechEngine
import FluidAudioEngine
import Foundation
import WhisperKitEngine
import ZclackCore

enum PipelineID: String, CaseIterable {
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

func makePipeline(_ id: PipelineID) throws -> any StreamingRecognizer {
    switch id {
    case .A:
        return AppleStreamingRecognizer()
    case .B:
        return TwoPassPipeline(
            pass1: AppleStreamingRecognizer(),
            detector: SileroUtteranceDetector(modelRoot: Paths.modelsRoot),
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

/// On-disk size of third-party models. nil = OS-managed (Apple assets).
func modelSizeMB(_ id: PipelineID) -> Double? {
    guard let manifest = try? ModelManifest.load() else { return nil }
    switch id {
    case .A: return nil
    case .B: return directorySizeMB(manifest.parakeet) + directorySizeMB(manifest.vad)
    case .C: return directorySizeMB(manifest.whisperTurbo)
    case .cSmall: return directorySizeMB(manifest.whisperSmall)
    }
}

func directorySizeMB(_ path: String) -> Double {
    let url = URL(filePath: path)
    guard let walker = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.totalFileAllocatedSizeKey]) else { return 0 }
    var bytes = 0
    for case let file as URL in walker {
        bytes += (try? file.resourceValues(forKeys: [.totalFileAllocatedSizeKey]).totalFileAllocatedSize) ?? 0
    }
    return Double(bytes) / 1_048_576
}
