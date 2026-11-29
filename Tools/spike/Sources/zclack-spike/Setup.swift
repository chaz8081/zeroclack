import AppleSpeechEngine
import FluidAudioEngine
import Foundation
import WhisperKitEngine

/// DEV ONLY: downloads third-party models from Hugging Face.
func fetchModels() async throws {
    print("DEV ONLY: downloading models from Hugging Face into \(Paths.modelsRoot.path)")
    try FileManager.default.createDirectory(at: Paths.modelsRoot, withIntermediateDirectories: true)
    try await FluidModelFetcher.fetchAll(to: Paths.modelsRoot)
    let whisperBase = Paths.modelsRoot.appending(path: "whisperkit")
    let tokenizers = Paths.modelsRoot.appending(path: "whisperkit-tokenizers")
    let turbo = try await WhisperModelFetcher.fetch(variant: "large-v3-v20240930_turbo", downloadBase: whisperBase, tokenizerFolder: tokenizers)
    let small = try await WhisperModelFetcher.fetch(variant: "small.en", downloadBase: whisperBase, tokenizerFolder: tokenizers)
    try ModelManifest(
        parakeet: FluidModelFetcher.parakeetDirectory(Paths.modelsRoot).path,
        vad: FluidModelFetcher.vadDirectory(Paths.modelsRoot).path,
        whisperTurbo: turbo.path,
        whisperSmall: small.path,
        whisperTokenizers: tokenizers.path
    ).save()
    print("Saved \(ModelManifest.url.path)")
}

/// Asks before letting macOS download Apple's speech model.
func installAppleAssets() async throws {
    let recognizer = AppleStreamingRecognizer()
    print("Apple speech asset status: \(await recognizer.assetStatus())")
    print("macOS will download the en-US speech model from Apple. zclack-spike itself makes no network request. Continue? [y/N]")
    guard readLine()?.lowercased() == "y" else {
        print("Skipped.")
        return
    }
    try await recognizer.installAssets()
    print("Status now: \(await recognizer.assetStatus())")
}
