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

/// Shared, lock-guarded slot for the locale resolved by `supportedLocale(equivalentTo:)`.
final class ResolvedLocaleBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Locale?

    var locale: Locale? {
        get { lock.withLock { value } }
        set { lock.withLock { value = newValue } }
    }
}

/// macOS SpeechAnalyzer + SpeechTranscriber. Volatile results become hypotheses,
/// finalized results become confirmed text.
public struct AppleStreamingRecognizer: StreamingRecognizer, TimedStreamingRecognizer {
    public let locale: Locale

    /// Keep the model resident so per-utterance latency excludes model load.
    private let resolvedLocale = ResolvedLocaleBox()

    let options = SpeechAnalyzer.Options(priority: .userInitiated, modelRetention: .processLifetime)

    public init(locale: Locale = Locale(identifier: "en-US")) {
        self.locale = locale
    }

    func makeTranscriber() -> SpeechTranscriber {
        SpeechTranscriber(
            locale: resolvedLocale.locale ?? locale,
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
        let supported = await resolveLocale()
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [makeTranscriber()]) {
            try await request.downloadAndInstall()
            // Reserve so the system does not purge the assets later.
            try await AssetInventory.reserve(locale: supported ?? locale)
        }
    }

    /// Reserves already-installed assets under this app's bundle id so the system does not
    /// purge them (ADR-008). Reserving never downloads anything.
    public func reserveAssets() async throws {
        let supported = await resolveLocale()
        try await AssetInventory.reserve(locale: supported ?? locale)
    }

    /// Resolves and remembers the supported locale equivalent to `locale`.
    @discardableResult
    private func resolveLocale() async -> Locale? {
        let supported = await SpeechTranscriber.supportedLocale(equivalentTo: locale)
        resolvedLocale.locale = supported
        return supported
    }

    public func prepare() async throws {
        guard SpeechTranscriber.isAvailable else { throw AppleSpeechError.unavailable }
        guard await resolveLocale() != nil else {
            throw AppleSpeechError.unsupportedLocale(locale.identifier)
        }
        guard await assetStatus() == .installed else { throw AppleSpeechError.assetsNotInstalled }

        // Warm up: load the model now (cold-load cost belongs to prepare, not run).
        let warmupTranscriber = makeTranscriber()
        let warmup = SpeechAnalyzer(modules: [warmupTranscriber], options: options)
        let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [warmupTranscriber])
        try await warmup.prepareToAnalyze(in: format)
        await warmup.cancelAndFinishNow()
    }

    public func run(audio: AsyncStream<AudioChunk>, emit: @escaping @Sendable (RecognitionEvent) -> Void) async throws {
        try await analyze(audio: audio) { text, range, isFinal in
            let plain = String(text.characters)
            if isFinal {
                emit(.confirmed(text: plain, span: TimeSpan(range)))
            } else {
                emit(.hypothesis(text: plain, audioEnd: range.end.seconds))
            }
        }
    }

    public func runTimed(audio: AsyncStream<AudioChunk>, emit: @escaping @Sendable (Pass1Result) -> Void) async throws {
        try await analyze(audio: audio) { text, range, isFinal in
            emit(Self.pass1Result(text: text, range: range, isFinal: isFinal))
        }
    }

    /// Splits a result into words timed by its `audioTimeRange` runs.
    static func pass1Result(text: AttributedString, range: CMTimeRange, isFinal: Bool) -> Pass1Result {
        let span = TimeSpan(range)
        let pieces = text.runs.map { run in
            TimedTokenizer.Piece(
                text: String(text[run.range].characters),
                span: run.audioTimeRange.flatMap(TimeSpan.init(validating:))
            )
        }
        return Pass1Result(
            text: String(text.characters),
            words: TimedTokenizer.words(from: pieces, fallback: span),
            span: span,
            isFinal: isFinal
        )
    }

    /// Feeds `audio` to a fresh analyzer and reports each result's text, range and finality.
    private func analyze(
        audio: AsyncStream<AudioChunk>,
        onResult: @escaping @Sendable (AttributedString, CMTimeRange, Bool) -> Void
    ) async throws {
        let transcriber = makeTranscriber()
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
            throw AppleSpeechError.noCompatibleAudioFormat
        }
        let analyzer = SpeechAnalyzer(modules: [transcriber], options: options)
        try await analyzer.prepareToAnalyze(in: format)
        let converter = try PCMConverter(from: AudioFormats.pipeline, to: format)

        let results = Task {
            for try await result in transcriber.results {
                let range = result.range
                guard range.isValid, !range.start.seconds.isNaN, !range.end.seconds.isNaN else { continue }
                onResult(result.text, range, result.isFinal)
            }
        }

        let exactRate = format.sampleRate == 16_000
        let inputs = AsyncThrowingStream<AnalyzerInput, Error> { continuation in
            let feeder = Task {
                do {
                    for await chunk in audio {
                        let buffer = try converter.convert(.make(samples: chunk.samples))
                        guard buffer.frameLength > 0 else { continue }
                        if exactRate {
                            let start = CMTime(value: CMTimeValue(chunk.startSample), timescale: 16_000)
                            continuation.yield(AnalyzerInput(buffer: buffer, bufferStartTime: start))
                        } else {
                            continuation.yield(AnalyzerInput(buffer: buffer))
                        }
                    }
                    let tail = try converter.convert(.make(samples: []), isFinal: true)
                    if tail.frameLength > 0 {
                        continuation.yield(AnalyzerInput(buffer: tail))
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in feeder.cancel() }
        }

        do {
            if let last = try await analyzer.analyzeSequence(inputs) {
                try await analyzer.finalizeAndFinish(through: last)
            } else {
                // No audio was analyzed: nothing to finalize.
                await analyzer.cancelAndFinishNow()
                do { try await results.value } catch is CancellationError {}
                return
            }
        } catch {
            await analyzer.cancelAndFinishNow()
            results.cancel()
            _ = try? await results.value
            throw error
        }
        try await results.value
    }
}

extension TimeSpan {
    init(_ range: CMTimeRange) {
        self.init(start: range.start.seconds, end: range.end.seconds)
    }

    /// nil for invalid or NaN ranges (Apple uses them for untimed text).
    init?(validating range: CMTimeRange) {
        guard range.isValid, !range.start.seconds.isNaN, !range.end.seconds.isNaN else { return nil }
        self.init(range)
    }
}
