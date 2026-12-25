import Foundation
import Synchronization
import Testing
@testable import ZclackCore

/// One final word per chunk, timed to the chunk.
private struct ChunkWords: TimedStreamingRecognizer {
    func prepare() async throws {}
    func runTimed(audio: AsyncStream<AudioChunk>, emit: @escaping @Sendable (Pass1Result) -> Void) async throws {
        for await chunk in audio {
            let span = TimeSpan(start: chunk.startTime, end: chunk.endTime)
            let word = TimedWord(text: "w\(chunk.startSample / 1600)", span: span)
            emit(Pass1Result(text: word.text, words: [word], span: span, isFinal: true))
        }
    }
}

private actor Script: UtteranceDetector {
    let boundaries: [Int: [UtteranceBoundary]]
    let failAt: Int?
    init(_ boundaries: [Int: [UtteranceBoundary]], failAt: Int? = nil) {
        self.boundaries = boundaries
        self.failAt = failAt
    }
    func prepare() async throws {}
    func process(_ chunk: AudioChunk) async throws -> [UtteranceBoundary] {
        if chunk.startSample == failAt { throw ScriptedFailure() }
        return boundaries[chunk.startSample] ?? []
    }
    func flush() async -> [UtteranceBoundary] { [] }
}

private struct ScriptedFailure: Error {}

/// Counts chunks and flushes; every chunk opens (or keeps open) an utterance.
private actor CountingDetector: UtteranceDetector {
    private(set) var processed = 0
    private(set) var flushes = 0
    func prepare() async throws {}
    func process(_ chunk: AudioChunk) async throws -> [UtteranceBoundary] {
        processed += 1
        return chunk.startSample == 0 ? [.speechStart(0)] : []
    }
    func flush() async -> [UtteranceBoundary] {
        flushes += 1
        return []
    }
}

private actor Pass2: SegmentRecognizer {
    var calls = 0
    let failFirst: Bool
    init(failFirst: Bool = false) { self.failFirst = failFirst }
    func prepare() async throws {}
    func transcribe(samples: [Float]) async throws -> String {
        calls += 1
        if failFirst, calls == 1 { throw ScriptedFailure() }
        return "seg\(samples.count)"
    }
}

/// Hears no words (Parakeet below its 0.3 s minimum, or audio it judges non-speech).
private struct Silent: SegmentRecognizer {
    let text: String
    func prepare() async throws {}
    func transcribe(samples: [Float]) async throws -> String { text }
}

/// Answers with `texts` by how many samples it hears.
private struct ByLength: SegmentRecognizer {
    let texts: [Int: String]
    func prepare() async throws {}
    func transcribe(samples: [Float]) async throws -> String {
        guard let text = texts[samples.count] else { throw ScriptedFailure() }
        return text
    }
}

private final class Collected: Sendable {
    private let events = Mutex<[TranscriptEvent]>([])
    func add(_ event: TranscriptEvent) { events.withLock { $0.append(event) } }
    var all: [TranscriptEvent] { events.withLock { $0 } }
    var pass1Count: Int { all.filter { if case .pass1 = $0 { true } else { false } }.count }
    var segments: [ConfirmedSegment] {
        all.compactMap { if case .pass2(let segment) = $0 { segment } else { nil } }
    }
}

@Suite struct DictationPipelineTests {
    private func run(_ pipeline: DictationPipeline, samples: [Float]) async throws -> Collected {
        let collected = Collected()
        try await pipeline.run(audio: .of(AudioChunk.split(samples))) { collected.add($0) }
        return collected
    }

    @Test func withoutRefinementOnlyPass1Runs() async throws {
        let pipeline = DictationPipeline(pass1: ChunkWords(), refinement: nil)
        #expect(!pipeline.refines)
        let out = try await run(pipeline, samples: Array(repeating: 0, count: 16_000))
        #expect(out.pass1Count == 10)
        #expect(out.segments.isEmpty)
    }

    @Test func closedUtteranceIsConfirmedWithItsCoverage() async throws {
        let detector = Script([0: [.speechStart(0)], 8_000: [.speechEnd(0.5)]])
        let pipeline = DictationPipeline(pass1: ChunkWords(), refinement: .init(detector: detector, pass2: Pass2()))
        #expect(pipeline.refines)
        let out = try await run(pipeline, samples: Array(repeating: 0, count: 16_000))
        #expect(out.pass1Count == 10)
        // Cut when chunk 5 arrives: 0.6 s buffered, so the 0.2 s end padding is clipped to 0.6 s.
        #expect(out.segments == [ConfirmedSegment(index: 0, text: "seg9600", coverage: TimeSpan(start: 0, end: 0.6))])
    }

    @Test func failedSegmentIsSkippedAndLaterSegmentsStillConfirm() async throws {
        let detector = Script([
            0: [.speechStart(0)], 4_800: [.speechEnd(0.3)],
            9_600: [.speechStart(0.6)], 12_800: [.speechEnd(0.8)],
        ])
        let pipeline = DictationPipeline(pass1: ChunkWords(), refinement: .init(detector: detector, pass2: Pass2(failFirst: true)), joinLimit: 0)
        let out = try await run(pipeline, samples: Array(repeating: 0, count: 16_000))
        #expect(out.pass1Count == 10)
        #expect(out.segments.map(\.index) == [1])
        let coverage = try #require(out.segments.first?.coverage)
        #expect(abs(coverage.start - 0.4) < 1e-9 && abs(coverage.end - 0.9) < 1e-9)
    }

    @Test func aFailedSegmentIsHeardAgainWithTheSpeechAfterThePause() async throws {
        let detector = Script([
            0: [.speechStart(0)], 4_800: [.speechEnd(0.3)],
            9_600: [.speechStart(0.6)], 12_800: [.speechEnd(0.8)],
        ])
        let pipeline = DictationPipeline(pass1: ChunkWords(), refinement: .init(detector: detector, pass2: Pass2(failFirst: true)))
        let out = try await run(pipeline, samples: Array(repeating: 0, count: 16_000))
        #expect(out.segments.map(\.index) == [0])
        let coverage = try #require(out.segments.first?.coverage)
        #expect(coverage.start == 0 && abs(coverage.end - 0.9) < 1e-9)
    }

    // Two utterances: 0–0.4 s alone is 6 400 samples, 0.5–1 s alone 8 000, both together 14 400.
    private func hearAgain(together: String, alone: String?) async throws -> [ConfirmedSegment] {
        let detector = Script([
            0: [.speechStart(0)], 4_800: [.speechEnd(0.3)],
            9_600: [.speechStart(0.6)], 14_400: [.speechEnd(0.9)],
        ])
        var texts = [6_400: "We'll be quite comfortable here, I told Conseil.", 14_400: together]
        texts[8_000] = alone
        let pipeline = DictationPipeline(
            pass1: ChunkWords(), refinement: .init(detector: detector, pass2: ByLength(texts: texts)), padding: 0.1)
        return try await run(pipeline, samples: Array(repeating: 0, count: 16_000)).segments
    }

    @Test func aSecondHearingThatKeepsTheWordsReplacesTheFirst() async throws {
        let together = "We'll be quite comfortable here, I told Conseil, guided by you."
        let segments = try await hearAgain(together: together, alone: "Guided by you.")
        #expect(segments.map(\.index) == [0, 0])
        #expect(segments.last?.text == together)
    }

    @Test(arguments: [
        "We'll be quite comfortable. Guided by you.", // loses the end of the first
        "Guided by you.", // loses all of it
    ])
    func aSecondHearingThatLosesWordsDoesNotDeleteThem(together: String) async throws {
        let segments = try await hearAgain(together: together, alone: "Guided by you.")
        #expect(segments.map(\.index) == [0, 0])
        #expect(segments.last?.text == "We'll be quite comfortable here, I told Conseil. Guided by you.")
        #expect(segments.last?.coverage.start == 0)
    }

    /// Parakeet's texts for a public recording: alone, it invented words for the new speech
    /// (ADR-026). The text of both together had them right.
    @Test func wordsInventedForTheNewSpeechAloneAreNotUsed() async throws {
        let together = "We'll be quite comfortable here, I told Conseil. I think it must have been."
        let segments = try await hearAgain(
            together: together, alone: "I think it must have been a little bit more than a little")
        #expect(segments.last?.text == together)
    }

    @Test func aPhraseMissingFromTheNewSpeechIsLeftToTheMerge() async throws {
        let together = "We'll be quite comfortable here, I told Conseil."
        let segments = try await hearAgain(together: together, alone: "Guided by you.")
        #expect(segments.last?.text == together)
    }

    @Test func whenTheNewSpeechCannotBeHeardAloneTheFirstHearingStays() async throws {
        let segments = try await hearAgain(together: "We'll be quite comfortable.", alone: nil)
        #expect(segments.map(\.text) == ["We'll be quite comfortable here, I told Conseil."])
    }

    @Test(arguments: ["", " \n "])
    func emptyPass2TextKeepsThePass1Words(text: String) async throws {
        let detector = Script([0: [.speechStart(0)], 8_000: [.speechEnd(0.5)]])
        let pipeline = DictationPipeline(pass1: ChunkWords(), refinement: .init(detector: detector, pass2: Silent(text: text)))
        let out = try await run(pipeline, samples: Array(repeating: 0, count: 16_000))
        #expect(out.pass1Count == 10)
        #expect(out.segments.isEmpty) // an empty segment would delete the pass-1 words it covers
    }

    @Test func detectorFailureKeepsPass1Running() async throws {
        let detector = Script([0: [.speechStart(0)]], failAt: 4_800)
        let pipeline = DictationPipeline(pass1: ChunkWords(), refinement: .init(detector: detector, pass2: Pass2()))
        let out = try await run(pipeline, samples: Array(repeating: 0, count: 16_000))
        #expect(out.pass1Count == 10)
        #expect(out.segments.isEmpty)
    }

    @Test func longUtteranceIsForceCutIntoContiguousSegments() async throws {
        // 3 s of tone with silence at 1.8–1.9 s; max segment 2 s searches 1.5–2.0 s.
        let samples: [Float] = (0..<48_000).map { (28_800..<30_400).contains($0) ? 0 : 0.5 }
        let detector = Script([0: [.speechStart(0)]])
        let pipeline = DictationPipeline(pass1: ChunkWords(), refinement: .init(detector: detector, pass2: Pass2()), maxSegment: 2, joinLimit: 0)
        let out = try await run(pipeline, samples: samples)
        #expect(out.segments.map(\.index) == [0, 1])
        // Frames align to 1.5 s; the five silent frames span 1.80–1.90 and the middle is 1.84–1.86.
        #expect(abs(out.segments[0].coverage.end - 1.85) < 0.000_1)
        #expect(out.segments[1].coverage.start == out.segments[0].coverage.end)
        #expect(out.segments[1].coverage.end == 3)
    }

    @Test func finishedAudioFlushesTheDetector() async throws {
        let detector = CountingDetector()
        let pipeline = DictationPipeline(pass1: ChunkWords(), refinement: .init(detector: detector, pass2: Pass2()))
        let out = try await run(pipeline, samples: Array(repeating: 0.5, count: 16_000))
        #expect(await detector.flushes == 1)
        #expect(out.segments.map(\.index) == [0]) // the open utterance closed at the end
    }

    @Test func cancelledRunDoesNotFlushTheDetector() async throws {
        let detector = CountingDetector()
        let pass2 = Pass2()
        let pipeline = DictationPipeline(pass1: ChunkWords(), refinement: .init(detector: detector, pass2: pass2))
        let (audio, input) = AsyncStream<AudioChunk>.makeStream()
        for chunk in AudioChunk.split(Array(repeating: 0.5, count: 4_800)) { input.yield(chunk) }
        let collected = Collected()
        let run = Task { try await pipeline.run(audio: audio) { collected.add($0) } }
        let clock = ContinuousClock()
        let end = clock.now + .seconds(2)
        while await detector.processed < 3, clock.now < end { try await Task.sleep(for: .milliseconds(5)) }
        #expect(await detector.processed == 3)
        run.cancel() // the audio stream is still open
        _ = try? await run.value
        #expect(await detector.flushes == 0)
        #expect(await pass2.calls == 0) // the open utterance was not closed and refined
        input.finish()
    }
}
