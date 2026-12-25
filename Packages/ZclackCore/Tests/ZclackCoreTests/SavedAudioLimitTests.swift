import Testing
@testable import ZclackCore

/// History audio keeps only the first 10 minutes (ADR-030).
@MainActor
@Suite struct SavedAudioLimitTests {
    private let second = AudioChunk.sampleRate
    private var limit: Int { 600 * AudioChunk.sampleRate }

    /// Dictates `count` samples in chunks of a second or less.
    private func dictate(_ count: Int, keepingAudio: Bool = true) async throws -> (DictationResult, heard: Int) {
        let capture = LimitCapture()
        let recognizer = CountingRecognizer()
        let session = DictationSession(capture: capture, inserter: NullInserter(), stopDeadline: .seconds(60))
        #expect(session.start(with: recognizer, keepingAudio: keepingAudio))
        var sent = 0
        while sent < count {
            let size = min(second, count - sent)
            // Each chunk carries its number, so a test can tell which ones were kept.
            capture.send(AudioChunk(samples: Array(repeating: Float(sent / second), count: size), startSample: sent))
            sent += size
        }
        let result = try #require(await session.stop())
        return (result, recognizer.heard)
    }

    @Test func theFirstTenMinutesAreKeptAndTheRecognizerHearsEverything() async throws {
        let (result, heard) = try await dictate(limit + 2 * second + 100)
        #expect(result.audio?.count == limit)
        #expect(result.audio?.first == 0)
        #expect(result.audio?.last == 599)
        #expect(result.audioWasCut)
        #expect(heard == limit + 2 * second + 100)
        #expect(result.text == "heard")
    }

    @Test func aDictationOfExactlyTenMinutesIsNotCut() async throws {
        let (result, _) = try await dictate(limit)
        #expect(result.audio?.count == limit)
        #expect(!result.audioWasCut)
    }

    @Test func aChunkAcrossTheLimitIsKeptInPart() async throws {
        let (result, heard) = try await dictate(limit + 1)
        #expect(result.audio?.count == limit)
        #expect(result.audioWasCut)
        #expect(heard == limit + 1)
    }

    @Test func nothingIsCutWhenNoAudioIsKept() async throws {
        let (result, _) = try await dictate(limit + second, keepingAudio: false)
        #expect(result.audio == nil)
        #expect(!result.audioWasCut)
    }
}

private final class LimitCapture: AudioCapture, @unchecked Sendable {
    private var continuation: AsyncStream<AudioChunk>.Continuation?
    let level: Float = 0
    var interruption: CaptureInterruption? { nil }

    func start() throws -> AsyncStream<AudioChunk> {
        let (stream, continuation) = AsyncStream<AudioChunk>.makeStream()
        self.continuation = continuation
        return stream
    }

    func send(_ chunk: AudioChunk) { continuation?.yield(chunk) }
    func stop() { continuation?.finish() }
    func prepare() {}
}

private final class CountingRecognizer: DictationRecognizer, @unchecked Sendable {
    let refines = false
    private(set) var heard = 0

    func run(audio: AsyncStream<AudioChunk>, emit: @escaping @Sendable (TranscriptEvent) -> Void) async throws {
        for await chunk in audio { heard += chunk.samples.count }
        let span = TimeSpan(start: 0, end: 1)
        emit(.pass1(Pass1Result(text: "heard", words: [TimedWord(text: "heard", span: span)], span: span, isFinal: true)))
    }
}

@MainActor
private final class NullInserter: TextInserter {
    let isSecureInputActive = false
    func insert(_ text: String) async -> InsertionOutcome { .pasted }
}
