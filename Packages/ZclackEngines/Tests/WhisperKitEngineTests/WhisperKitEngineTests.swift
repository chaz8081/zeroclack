import Foundation
import Synchronization
import Testing
import ZclackAudio
import ZclackCore
@testable import WhisperKitEngine

private let env = ProcessInfo.processInfo.environment
private let integration = env["ZCLACK_INTEGRATION"] == "1"
    && env["ZCLACK_WHISPER_MODEL"] != nil
    && env["ZCLACK_WHISPER_TOKENIZERS"] != nil

private func repoRoot(_ file: String = #filePath) -> URL {
    var url = URL(filePath: file)
    for _ in 0..<5 { url.deleteLastPathComponent() }
    return url
}

@Test func runWithoutPrepareThrows() async {
    let recognizer = WhisperLocalAgreementRecognizer(
        modelFolder: URL(filePath: "/nonexistent"), tokenizerFolder: URL(filePath: "/nonexistent"))
    await #expect(throws: WhisperEngineError.notPrepared) {
        try await recognizer.run(audio: .of([])) { _ in }
    }
}

@Test func prepareThrowsWhenTokenizerIsMissing() async throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: "zclack-empty-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    // No model either: the tokenizer check must run before WhisperKit loads anything.
    let recognizer = WhisperLocalAgreementRecognizer(modelFolder: URL(filePath: "/nonexistent"), tokenizerFolder: folder)
    await #expect(throws: WhisperEngineError.tokenizerMissing(folder.path)) {
        try await recognizer.prepare()
    }
}

@Test(.enabled(if: integration))
func whisperTranscribesSmokeFixture() async throws {
    let samples = try AudioFileLoader.loadPipelineSamples(url: repoRoot().appending(path: "Tests/fixtures/smoke/fox.aiff"))
    let recognizer = WhisperLocalAgreementRecognizer(
        modelFolder: URL(filePath: env["ZCLACK_WHISPER_MODEL"]!),
        tokenizerFolder: URL(filePath: env["ZCLACK_WHISPER_TOKENIZERS"]!))
    try await recognizer.prepare()
    let recorder = EventRecorder()
    try await recognizer.run(audio: .of(AudioChunk.split(samples))) { recorder.record($0) }
    let text = Transcript.final(from: recorder.events)
    let wer = WordErrorRate.compute(reference: "The quick brown fox jumps over the lazy dog.", hypothesis: text)
    #expect(wer.rate < 0.2, "transcript: \(text)")
}

@Test func segmentFilterDropsSilenceHallucinations() {
    #expect(WhisperLocalAgreementRecognizer.isLikelySpeech(
        text: " The quick brown fox.", avgLogprob: -0.2, compressionRatio: 1.0))
    #expect(!WhisperLocalAgreementRecognizer.isLikelySpeech(
        text: " Thank you.", avgLogprob: -1.2, compressionRatio: 1.0))
    #expect(!WhisperLocalAgreementRecognizer.isLikelySpeech(
        text: " you you you you you you", avgLogprob: -0.2, compressionRatio: 2.6))
    // Observed from small.en on 5 s of digital silence: avgLogprob -0.31, compressionRatio 0.97.
    #expect(!WhisperLocalAgreementRecognizer.isLikelySpeech(
        text: " [BLANK_AUDIO]", avgLogprob: -0.31, compressionRatio: 0.97))
    #expect(!WhisperLocalAgreementRecognizer.isLikelySpeech(
        text: " (music)", avgLogprob: -0.3, compressionRatio: 1.0))
}

@Test(.enabled(if: integration))
func whisperStaysQuietOnDigitalSilence() async throws {
    let recognizer = WhisperLocalAgreementRecognizer(
        modelFolder: URL(filePath: env["ZCLACK_WHISPER_MODEL"]!),
        tokenizerFolder: URL(filePath: env["ZCLACK_WHISPER_TOKENIZERS"]!))
    try await recognizer.prepare()
    let recorder = EventRecorder()
    let samples = [Float](repeating: 0, count: 5 * AudioChunk.sampleRate)
    try await recognizer.run(audio: .of(AudioChunk.split(samples))) { recorder.record($0) }
    #expect(Transcript.final(from: recorder.events) == "", "events: \(recorder.events)")
}

// MARK: - Streaming loop with a fake decoder (no model needed)

private func silence(seconds: Double) -> [Float] {
    [Float](repeating: 0, count: Int(seconds * Double(AudioChunk.sampleRate)))
}

private func word(_ text: String, _ start: TimeInterval, _ end: TimeInterval) -> TimedWord {
    TimedWord(text: text, span: TimeSpan(start: start, end: end))
}

/// Thread-safe log of fake decoder calls.
private final class DecodeLog: Sendable {
    struct Call: Sendable {
        let sampleCount: Int
        let offset: TimeInterval
    }

    private let storage = Mutex<[Call]>([])

    /// Records a call and returns its 1-based index.
    func record(_ samples: [Float], _ offset: TimeInterval) -> Int {
        storage.withLock {
            $0.append(Call(sampleCount: samples.count, offset: offset))
            return $0.count
        }
    }

    var calls: [Call] { storage.withLock { $0 } }
}

private func makeRecognizer(stepSeconds: TimeInterval = 1.0, maxBufferSeconds: TimeInterval = 15) -> WhisperLocalAgreementRecognizer {
    WhisperLocalAgreementRecognizer(
        modelFolder: URL(filePath: "/nonexistent"),
        tokenizerFolder: URL(filePath: "/nonexistent"),
        stepSeconds: stepSeconds,
        maxBufferSeconds: maxBufferSeconds)
}

@Test func slowDecodeCoalescesInsteadOfBuildingBacklog() async throws {
    let recognizer = makeRecognizer()
    let log = DecodeLog()
    let (gate, openGate) = AsyncStream<Void>.makeStream()
    let (audio, input) = AsyncStream<AudioChunk>.makeStream()
    let total = 10 * AudioChunk.sampleRate

    async let finished: Void = recognizer.stream(audio: audio, decode: { samples, offset in
        // The first decode stalls until all 10 s of audio has arrived.
        if log.record(samples, offset) == 1 { for await _ in gate {} }
        return []
    }, emit: { _ in })

    for chunk in AudioChunk.split(silence(seconds: 10), chunkSize: AudioChunk.sampleRate) { input.yield(chunk) }
    input.finish()
    try await Task.sleep(for: .milliseconds(300))
    openGate.finish()
    try await finished

    let calls = log.calls
    // Stalled decode, at most one coalesced tick, then the final decode. Old loop: 11 decodes.
    #expect(calls.count <= 3, "decodes: \(calls.map(\.sampleCount))")
    #expect(calls.last?.sampleCount == total)
}

@Test func bufferStartsAtFirstChunkTime() async throws {
    let recognizer = makeRecognizer()
    let log = DecodeLog()
    let chunks = AudioChunk.split(silence(seconds: 2), startSample: AudioChunk.sampleRate)
    try await recognizer.stream(audio: .of(chunks), decode: { samples, offset in
        _ = log.record(samples, offset)
        return []
    }, emit: { _ in })
    #expect(!log.calls.isEmpty)
    #expect(log.calls.allSatisfy { $0.offset == 1.0 }, "offsets: \(log.calls.map(\.offset))")
}

@Test func emptyDecodeKeepsPendingHypothesis() async throws {
    let recognizer = makeRecognizer()
    let log = DecodeLog()
    let recorder = EventRecorder()
    // Only the first decode hears words; later ones (silence, suppressed hallucination) are empty.
    try await recognizer.stream(audio: .of(AudioChunk.split(silence(seconds: 2))), decode: { samples, offset in
        log.record(samples, offset) == 1 ? [word("hello", 0.2, 0.5), word("world", 0.5, 0.9)] : []
    }, emit: { recorder.record($0) })
    #expect(log.calls.count >= 2)
    #expect(Transcript.final(from: recorder.events) == "hello world")
}

@Test func bufferStaysBoundedDuringSilence() async throws {
    let recognizer = makeRecognizer(stepSeconds: 1, maxBufferSeconds: 3)
    let log = DecodeLog()
    let (decoded, signal) = AsyncStream<Void>.makeStream()
    let (audio, input) = AsyncStream<AudioChunk>.makeStream()

    async let finished: Void = recognizer.stream(audio: audio, decode: { samples, offset in
        _ = log.record(samples, offset)
        signal.yield()
        return []
    }, emit: { _ in })

    // Feed 10 s of silence one step at a time, waiting for each decode.
    var decodes = decoded.makeAsyncIterator()
    for chunk in AudioChunk.split(silence(seconds: 10), chunkSize: AudioChunk.sampleRate) {
        input.yield(chunk)
        await decodes.next()
    }
    input.finish()
    try await finished

    let longest = log.calls.map(\.sampleCount).max() ?? 0
    // Trimmed to one step whenever it exceeds 3 s; never more than 3 s + one step.
    #expect(longest <= 4 * AudioChunk.sampleRate, "decode sizes: \(log.calls.map(\.sampleCount))")
}

@Test func hypothesesExcludeConfirmedWords() async throws {
    let recognizer = makeRecognizer()
    let recorder = EventRecorder()
    // Every decode hears the same two words: the first decode is pending, the second confirms them.
    try await recognizer.stream(audio: .of(AudioChunk.split(silence(seconds: 2))), decode: { _, _ in
        [word("hello", 0.2, 0.5), word("world", 0.5, 0.9)]
    }, emit: { recorder.record($0) })

    let hypotheses = recorder.events.compactMap { event -> String? in
        guard case .hypothesis(let text, _) = event else { return nil }
        return text
    }
    #expect(hypotheses == ["hello world"], "events: \(recorder.events)")
    #expect(Transcript.final(from: recorder.events) == "hello world")
}

@Test func futureTimestampsAreDropped() async throws {
    let recognizer = makeRecognizer()
    let log = DecodeLog()
    let recorder = EventRecorder()
    // Every decode carries a bogus word 100 s past the 3 s of audio. If it were committed,
    // committedEnd would jump to 100.5 s and the real word "b" would never be confirmed.
    try await recognizer.stream(audio: .of(AudioChunk.split(silence(seconds: 3))), decode: { samples, offset in
        let call = log.record(samples, offset)
        var words = [word("a", 0.1, 0.3)]
        if call >= 2 { words.append(word("b", 1.2, 1.5)) }
        words.append(word("bogus", 100, 100.5))
        return words
    }, emit: { recorder.record($0) })
    #expect(log.calls.count >= 3)
    #expect(Transcript.final(from: recorder.events) == "a b", "events: \(recorder.events)")
}

@Test func futureWordFilterKeepsWordsWithinSlack() {
    let words = [word("in", 1.0, 1.2), word("edge", 2.4, 2.6), word("late", 2.6, 2.8)]
    // 2 s of audio at offset 0: limit is 2.5 s.
    let kept = WhisperLocalAgreementRecognizer.droppingFutureWords(words, offset: 0, sampleCount: 2 * AudioChunk.sampleRate)
    #expect(kept.map(\.text) == ["in", "edge"])
}
