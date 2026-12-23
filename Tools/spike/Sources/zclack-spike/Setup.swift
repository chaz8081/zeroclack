import AppleSpeechEngine
import FluidAudioEngine
import FluidModelDownload
import Foundation
import WhisperKitEngine

/// DEV ONLY: downloads third-party models from Hugging Face. With `appOnly`, only the ones the
/// app bundles (Parakeet, Silero VAD); the spike's manifest needs them all, so it isn't written.
func fetchModels(appOnly: Bool) async throws {
    print("DEV ONLY: downloading models from Hugging Face into \(Paths.modelsRoot.path)")
    try FileManager.default.createDirectory(at: Paths.modelsRoot, withIntermediateDirectories: true)
    try await FluidModelFetcher.fetchAll(to: Paths.modelsRoot)
    if appOnly { return }
    let whisperBase = Paths.modelsRoot.appending(path: "whisperkit")
    let tokenizers = Paths.modelsRoot.appending(path: "whisperkit-tokenizers")
    let turbo = try await WhisperModelFetcher.fetch(variant: "large-v3-v20240930_turbo", downloadBase: whisperBase, tokenizerFolder: tokenizers)
    let small = try await WhisperModelFetcher.fetch(variant: "small.en", downloadBase: whisperBase, tokenizerFolder: tokenizers)
    try ModelManifest(
        parakeet: FluidModelPaths.parakeetDirectory(Paths.modelsRoot).path,
        vad: FluidModelPaths.vadDirectory(Paths.modelsRoot).path,
        whisperTurbo: turbo.path,
        whisperSmall: small.path,
        whisperTokenizers: tokenizers.path
    ).save()
    print("Saved \(ModelManifest.url.path)")
}

/// Asks before letting macOS download Apple's speech model. Does nothing if already installed.
func installAppleAssets() async throws {
    let recognizer = AppleStreamingRecognizer()
    let status = await recognizer.assetStatus()
    guard status != .installed else {
        print("Apple en-US speech assets are already installed for this app. Nothing to do.")
        return
    }
    print("Apple speech asset status: \(status)")
    print("""
    macOS will download the en-US speech model from Apple once and reserve it for this app \
    (a persistent reservation that keeps the model installed). The download is done by macOS; \
    zclack-spike itself makes no network request. Continue? [y/N]
    """)
    let answer = readLine()?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard answer == "y" || answer == "yes" else {
        print("Skipped.")
        return
    }
    try await recognizer.installAssets()
    print("Status now: \(await recognizer.assetStatus())")
}
