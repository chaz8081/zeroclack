import Foundation
import Testing
import ZclackAudio
import ZclackCore
@testable import Zclack

@MainActor
@Suite struct ErrorLogConnectionTests {
    private let log = ErrorLog(write: { _ in })

    @Test func historyThatCannotBeOpened() throws {
        let suite = "zclack-errorlog-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let file = FileManager.default.temporaryDirectory.appending(path: suite)
        try Data().write(to: file)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: file)
        }
        // The history folder's place is taken by a file.
        let history = HistoryStore(defaults: defaults, folder: file, log: log)
        history.load()
        #expect(history.lastError != nil)
        #expect(log.entries.map(\.event.line).allSatisfy { $0.hasPrefix("error at history: ") })
        #expect(log.entries.count == 1)
    }
}

private struct RecognitionBroke: Error {}

private struct BrokenRecognizer: DictationRecognizer {
    var refines: Bool { false }
    func run(audio: AsyncStream<AudioChunk>, emit: @escaping @Sendable (TranscriptEvent) -> Void) async throws {
        for await _ in audio {}
        throw RecognitionBroke()
    }
}

/// Goes on long after the stop.
private struct StuckRecognizer: DictationRecognizer {
    var refines: Bool { false }
    func run(audio: AsyncStream<AudioChunk>, emit: @escaping @Sendable (TranscriptEvent) -> Void) async throws {
        for await _ in audio {}
        try await Task.sleep(for: .seconds(30))
    }
}

extension AppModelTests {
    @Test func logsAMicrophoneThatDoesNotStart() {
        let log = ErrorLog(write: { _ in })
        let model = makeModel(log: log)
        capture.failStarts()
        model.startDictation()
        #expect(log.entries.map(\.event.line) == [
            "error at microphone start: AudioIOError.noInputDevice, domain ZclackAudio.AudioIOError, code "
                + "\((AudioIOError.noInputDevice as NSError).code)",
        ])
    }

    @Test func logsARecognitionFailure() async {
        let log = ErrorLog(write: { _ in })
        let model = makeModel(makeRecognizer: { _, _ in BrokenRecognizer() }, log: log)
        model.startDictation()
        await model.stopDictation()
        #expect(log.entries.count == 1)
        #expect(log.entries.first?.event.line.hasPrefix("error at recognition: RecognitionBroke, ") == true)
    }

    @Test func logsADictationThatMissedItsStopDeadline() async {
        let log = ErrorLog(write: { _ in })
        let model = makeModel(
            stopDeadline: .milliseconds(20), makeRecognizer: { _, _ in StuckRecognizer() }, log: log)
        model.startDictation()
        await model.stopDictation()
        #expect(log.entries.map(\.event) == [.missedStopDeadline])
    }
}
