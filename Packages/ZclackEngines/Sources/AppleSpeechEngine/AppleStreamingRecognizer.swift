@preconcurrency import AVFoundation
import Foundation
import Speech
import ZclackAudio
import ZclackCore

public enum AppleSpeechError: Error, Equatable {
    case unavailable
    case unsupportedLocale(String)
    case assetsNotInstalled
    case noCompatibleAudioFormat
}

/// macOS SpeechAnalyzer + SpeechTranscriber. Volatile results become hypotheses,
/// finalized results become confirmed text.
public struct AppleStreamingRecognizer: StreamingRecognizer {
    public let locale: Locale

    public init(locale: Locale = Locale(identifier: "en-US")) {
        self.locale = locale
    }

    func makeTranscriber() -> SpeechTranscriber {
        SpeechTranscriber(
            locale: locale,
            transcriptionOptions: [],
            reportingOptions: [.volatileResults, .fastResults],
            attributeOptions: [.audioTimeRange]
        )
    }

    public func assetStatus() async -> AssetInventory.Status {
        await AssetInventory.status(forModules: [makeTranscriber()])
    }

    /// Asks macOS to download the speech model. Call only after the user agrees:
    /// the OS (not zclack) contacts Apple.
    public func installAssets() async throws {
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [makeTranscriber()]) {
            try await request.downloadAndInstall()
        }
    }

    public func prepare() async throws {
        guard SpeechTranscriber.isAvailable else { throw AppleSpeechError.unavailable }
        guard await SpeechTranscriber.supportedLocale(equivalentTo: locale) != nil else {
            throw AppleSpeechError.unsupportedLocale(locale.identifier)
        }
        guard await assetStatus() == .installed else { throw AppleSpeechError.assetsNotInstalled }
    }

    public func run(audio: AsyncStream<AudioChunk>, emit: @escaping @Sendable (RecognitionEvent) -> Void) async throws {
        let transcriber = makeTranscriber()
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
            throw AppleSpeechError.noCompatibleAudioFormat
        }
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        try await analyzer.prepareToAnalyze(in: format)
        let converter = try PCMConverter(from: AudioFormats.pipeline, to: format)

        let results = Task {
            for try await result in transcriber.results {
                let text = String(result.text.characters)
                if result.isFinal {
                    emit(.confirmed(text: text, span: TimeSpan(result.range)))
                } else {
                    emit(.hypothesis(text: text, audioEnd: result.range.end.seconds))
                }
            }
        }

        let inputs = AsyncStream<AnalyzerInput> { continuation in
            let feeder = Task {
                for await chunk in audio {
                    guard let buffer = try? converter.convert(.make(samples: chunk.samples)),
                          buffer.frameLength > 0 else { continue }
                    continuation.yield(AnalyzerInput(buffer: buffer))
                }
                if let tail = try? converter.convert(.make(samples: []), isFinal: true), tail.frameLength > 0 {
                    continuation.yield(AnalyzerInput(buffer: tail))
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in feeder.cancel() }
        }

        do {
            if let last = try await analyzer.analyzeSequence(inputs) {
                try await analyzer.finalizeAndFinish(through: last)
            } else {
                await analyzer.cancelAndFinishNow()
            }
        } catch {
            await analyzer.cancelAndFinishNow()
            results.cancel()
            throw error
        }
        try await results.value
    }
}

extension TimeSpan {
    init(_ range: CMTimeRange) {
        self.init(start: range.start.seconds, end: range.end.seconds)
    }
}
