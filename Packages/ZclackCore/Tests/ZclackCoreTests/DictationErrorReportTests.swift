import Testing
import ZclackCore

private struct MicrophoneBroke: Error {}
private struct EngineBroke: Error {}

private final class StubCapture: AudioCapture, @unchecked Sendable {
    let fails: Bool
    private var sink: AsyncStream<AudioChunk>.Continuation?
    var interruption: CaptureInterruption? { nil }

    init(fails: Bool = false) { self.fails = fails }

    func start() throws -> AsyncStream<AudioChunk> {
        if fails { throw MicrophoneBroke() }
        let (stream, sink) = AsyncStream<AudioChunk>.makeStream()
        self.sink = sink
        return stream
    }

    func stop() { sink?.finish() }
}

private struct FailingRecognizer: DictationRecognizer {
    let error: any Error
    var refines: Bool { false }
    func run(audio: AsyncStream<AudioChunk>, emit: @escaping @Sendable (TranscriptEvent) -> Void) async throws {
        for await _ in audio {}
        throw error
    }
}

@MainActor
private final class NoInserter: TextInserter {
    var isSecureInputActive: Bool { false }
    func insert(_ text: String) async -> InsertionOutcome { .pasted }
}

@MainActor
@Suite struct DictationErrorReportTests {
    private final class Reports {
        var all: [(stage: DictationFailureStage, type: String)] = []
    }

    private func session(_ capture: StubCapture, _ reports: Reports) -> DictationSession {
        let session = DictationSession(capture: capture, inserter: NoInserter())
        session.onError = { reports.all.append(($0, String(describing: type(of: $1)))) }
        return session
    }

    @Test func aMicrophoneThatDoesNotStart() {
        let reports = Reports()
        let session = session(StubCapture(fails: true), reports)
        #expect(!session.start(with: FailingRecognizer(error: EngineBroke())))
        #expect(reports.all.map(\.stage) == [.captureStart])
        #expect(reports.all.map(\.type) == ["MicrophoneBroke"])
        #expect(session.lastResult?.failure == "The microphone couldn't start. Try again.")
    }

    @Test func aFailedRunIsReportedBeforeItsResult() async {
        let reports = Reports()
        let session = session(StubCapture(), reports)
        session.start(with: FailingRecognizer(error: EngineBroke()))
        let result = await session.stop()
        #expect(reports.all.map(\.stage) == [.pipeline])
        #expect(reports.all.map(\.type) == ["EngineBroke"])
        #expect(result?.failure == "Speech recognition stopped unexpectedly. Try again.")
    }

    @Test func aCancelledRunIsNotAFailure() async {
        let reports = Reports()
        let session = session(StubCapture(), reports)
        session.start(with: FailingRecognizer(error: CancellationError()))
        _ = await session.stop()
        #expect(reports.all.isEmpty)
    }
}
