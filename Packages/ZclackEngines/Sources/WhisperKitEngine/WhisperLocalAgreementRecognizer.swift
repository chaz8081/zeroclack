import Foundation
import Synchronization
@preconcurrency import WhisperKit
import ZclackCore

public enum WhisperEngineError: Error, Equatable {
    case notPrepared
    /// No `tokenizer.json` under the given folder. WhisperKit would fall back to downloading it.
    case tokenizerMissing(String)
}

/// Pipeline C: re-decode a growing buffer every `stepSeconds` and confirm text with LocalAgreement-2.
/// One `run` at a time per instance.
public final class WhisperLocalAgreementRecognizer: StreamingRecognizer, @unchecked Sendable {
    private let modelFolder: URL
    private let tokenizerFolder: URL
    private let stepSeconds: TimeInterval
    private let maxBufferSeconds: TimeInterval
    private let options = DecodingOptions(
        language: "en",
        temperatureFallbackCount: 0,
        usePrefillPrompt: true,
        skipSpecialTokens: true,
        wordTimestamps: true
    )
    private var pipe: WhisperKit?

    public init(modelFolder: URL, tokenizerFolder: URL, stepSeconds: TimeInterval = 1.0, maxBufferSeconds: TimeInterval = 15) {
        self.modelFolder = modelFolder
        self.tokenizerFolder = tokenizerFolder
        self.stepSeconds = stepSeconds
        self.maxBufferSeconds = maxBufferSeconds
    }

    public func prepare() async throws {
        // Strictly offline: WhisperKit downloads the tokenizer when it finds none locally.
        guard Self.containsTokenizer(tokenizerFolder) else {
            throw WhisperEngineError.tokenizerMissing(tokenizerFolder.path)
        }
        pipe = try await WhisperKit(WhisperKitConfig(
            modelFolder: modelFolder.path,
            tokenizerFolder: tokenizerFolder,
            verbose: false,
            prewarm: true,
            load: true,
            download: false
        ))
    }

    private static func containsTokenizer(_ folder: URL) -> Bool {
        guard let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil) else {
            return false
        }
        for case let file as URL in files where file.lastPathComponent == "tokenizer.json" {
            return true
        }
        return false
    }

    public func run(audio: AsyncStream<ZclackCore.AudioChunk>, emit: @escaping @Sendable (RecognitionEvent) -> Void) async throws {
        guard let pipe else { throw WhisperEngineError.notPrepared }
        try await stream(audio: audio, decode: { try await self.decode(pipe, $0, offset: $1) }, emit: emit)
    }

    /// The streaming loop, with the decoder injected so tests can run it without a model.
    /// `decode` gets the buffered samples and their absolute start time, and returns absolute word times.
    func stream(
        audio: AsyncStream<ZclackCore.AudioChunk>,
        decode: (_ samples: [Float], _ offset: TimeInterval) async throws -> [TimedWord],
        emit: @escaping @Sendable (RecognitionEvent) -> Void
    ) async throws {
        let sampleRate = Double(ZclackCore.AudioChunk.sampleRate)
        let stepSamples = max(1, Int((stepSeconds * sampleRate).rounded()))
        let inbox = Inbox()
        // Decoding runs apart from input: a decode slower than `stepSeconds` coalesces ticks
        // instead of queueing one decode per step behind real-time audio.
        let (ticks, tick) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let feeder = Task {
            var sinceTick = 0
            for await chunk in audio {
                inbox.append(chunk)
                sinceTick += chunk.samples.count
                if sinceTick >= stepSamples {
                    sinceTick = 0
                    tick.yield()
                }
            }
            tick.finish()
        }
        defer { feeder.cancel() }

        var buffer: [Float] = []
        var bufferStart: TimeInterval = 0
        var started = false
        var agreement = LocalAgreement()

        func drain() {
            let (samples, firstStart) = inbox.take()
            if !started, let firstStart {
                bufferStart = firstStart
                started = true
            }
            buffer.append(contentsOf: samples)
        }

        func confirm(_ words: [TimedWord]) {
            guard let first = words.first, let last = words.last else { return }
            emit(.confirmed(text: words.joinedText, span: TimeSpan(start: first.span.start, end: last.span.end)))
        }

        for await _ in ticks {
            drain()
            let audioEnd = bufferStart + Double(buffer.count) / sampleRate

            // An empty decode (silence, suppressed hallucination) must not erase the pending hypothesis.
            let words = Self.droppingFutureWords(try await decode(buffer, bufferStart), offset: bufferStart, sampleCount: buffer.count)
            if !words.isEmpty {
                confirm(agreement.insert(words))
                // Like Apple's volatile results: the hypothesis is only the unconfirmed tail.
                let tail = words.filter { $0.span.start >= agreement.committedEnd }
                if !tail.isEmpty { emit(.hypothesis(text: tail.joinedText, audioEnd: audioEnd)) }
            }

            if audioEnd - bufferStart > maxBufferSeconds {
                if agreement.committedEnd <= bufferStart { confirm(agreement.flush()) }
                // Nothing committed (e.g. silence): keep only the last step so the buffer stays bounded.
                let cut = agreement.committedEnd > bufferStart
                    ? agreement.committedEnd
                    : max(bufferStart, audioEnd - stepSeconds)
                let drop = min(buffer.count, Int(((cut - bufferStart) * sampleRate).rounded()))
                buffer.removeFirst(drop)
                bufferStart += Double(drop) / sampleRate
            }
        }
        drain()
        if !buffer.isEmpty {
            let words = Self.droppingFutureWords(try await decode(buffer, bufferStart), offset: bufferStart, sampleCount: buffer.count)
            if !words.isEmpty { confirm(agreement.insert(words)) }
        }
        confirm(agreement.flush())
    }

    /// Drops words that start after the decoded audio ends (plus 0.5 s of slack). Whisper can emit
    /// bogus far-future timestamps; once committed, such a word would advance `committedEnd` past
    /// all real speech and LocalAgreement would discard every later word.
    static func droppingFutureWords(_ words: [TimedWord], offset: TimeInterval, sampleCount: Int) -> [TimedWord] {
        let limit = offset + Double(sampleCount) / Double(ZclackCore.AudioChunk.sampleRate) + 0.5
        return words.filter { $0.span.start <= limit }
    }

    /// Whisper's usual silence guard is the no-speech probability, but WhisperKit hard-codes
    /// `noSpeechProb` to 0, and with temperature fallback disabled its `logProbThreshold` and
    /// `compressionRatioThreshold` never act either. Nothing else stops silence from decoding
    /// to hallucinated text, so drop segments that fail Whisper's default thresholds here.
    /// Also drop non-speech annotations such as `[BLANK_AUDIO]` or `(music)`: small.en emits
    /// `[BLANK_AUDIO]` on digital silence with high confidence, so the thresholds keep it.
    static func isLikelySpeech(text: String, avgLogprob: Float, compressionRatio: Float) -> Bool {
        avgLogprob >= -1.0 && compressionRatio <= 2.4 && !isAnnotation(text)
    }

    /// True when the whole text is one bracketed or parenthesized tag.
    private static func isAnnotation(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = trimmed.first, let last = trimmed.last, trimmed.count >= 2 else { return false }
        return (first == "[" && last == "]") || (first == "(" && last == ")")
    }

    private func decode(_ pipe: WhisperKit, _ samples: [Float], offset: TimeInterval) async throws -> [TimedWord] {
        let results = try await pipe.transcribe(audioArray: samples, decodeOptions: options)
        let segments = results.flatMap(\.segments).filter {
            Self.isLikelySpeech(text: $0.text, avgLogprob: $0.avgLogprob, compressionRatio: $0.compressionRatio)
        }
        return segments.flatMap { $0.words ?? [] }.compactMap { word in
            let text = word.word.trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty else { return nil }
            return TimedWord(text: text, span: TimeSpan(start: offset + Double(word.start), end: offset + Double(word.end)))
        }
    }
}

/// Samples received by the feeder task and not yet moved into the decode buffer.
private final class Inbox: Sendable {
    private struct State {
        var samples: [Float] = []
        var firstStart: TimeInterval?
    }

    private let state = Mutex(State())

    func append(_ chunk: ZclackCore.AudioChunk) {
        state.withLock { state in
            if state.firstStart == nil { state.firstStart = chunk.startTime }
            state.samples.append(contentsOf: chunk.samples)
        }
    }

    /// Removes and returns pending samples, plus the session start time once known.
    func take() -> (samples: [Float], firstStart: TimeInterval?) {
        state.withLock { state in
            defer { state.samples = [] }
            return (state.samples, state.firstStart)
        }
    }
}
