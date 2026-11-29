import Foundation
@preconcurrency import WhisperKit

/// DEV ONLY. Downloads a WhisperKit CoreML model and caches its tokenizer for offline use.
public enum WhisperModelFetcher {
    public static func fetch(variant: String, downloadBase: URL, tokenizerFolder: URL) async throws -> URL {
        let folder = try await WhisperKit.download(variant: variant, downloadBase: downloadBase)
        // Loading once while online caches the tokenizer into tokenizerFolder.
        _ = try await WhisperKit(WhisperKitConfig(
            modelFolder: folder.path,
            tokenizerFolder: tokenizerFolder,
            verbose: false,
            load: true,
            download: false
        ))
        return folder
    }
}
