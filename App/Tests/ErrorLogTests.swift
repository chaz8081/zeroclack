import Foundation
import Synchronization
import Testing
import ZclackCore
@testable import Zclack

/// What an error could carry. None of it may reach the log.
private let secrets = ["Zebras juggle marmalade", "/Users/alex/Secret Plans.txt", "Alex Example", "Mail"]

private enum Wordy: Error, LocalizedError, CustomStringConvertible, CustomDebugStringConvertible, CustomNSError {
    case spoke(String, path: URL)
    case silent

    var errorDescription: String? { secrets.joined(separator: " ") }
    var failureReason: String? { secrets[0] }
    var description: String { secrets[0] }
    var debugDescription: String { secrets[0] }
    static var errorDomain: String { secrets[0] }
    var errorCode: Int { 7 }
    var errorUserInfo: [String: Any] { [NSLocalizedDescriptionKey: secrets[0], NSFilePathErrorKey: secrets[1]] }
}

private struct WordyStruct: Error, CustomStringConvertible {
    let text = secrets[0]
    var description: String { text }
}

enum LogProbeError: Error {
    case broke(String)
    case quiet
}

private func expectNoSecrets(_ text: String, sourceLocation: SourceLocation = #_sourceLocation) {
    for secret in secrets + ["Zebras", "alex", "Alex", "Secret"] {
        #expect(!text.contains(secret), sourceLocation: sourceLocation)
    }
}

@Suite struct ErrorLogTests {
    private func log() -> ErrorLog { ErrorLog(write: { _ in }) }

    @Test func keepsTheTypeCaseAndCodeButNoneOfTheWords() throws {
        let written = Mutex<[String]>([])
        let log = ErrorLog(write: { event in written.withLock { $0.append(event.line) } })
        let errors: [any Error] = [
            Wordy.spoke(secrets[0], path: URL(filePath: secrets[1])), Wordy.silent, WordyStruct(),
            NSError(domain: secrets[0], code: 3, userInfo: [NSLocalizedDescriptionKey: secrets[2]]),
            NSError(domain: "Mail", code: 4),
        ]
        for error in errors { log.record(error, at: .recognition) }

        for entry in log.entries {
            expectNoSecrets(entry.event.line)
            expectNoSecrets("\(entry)")
        }
        let lines = written.withLock { $0 }
        lines.forEach { expectNoSecrets($0) }
        try #require(lines.count == 5)
        #expect(lines[0] == "error at recognition: Wordy.spoke, domain other, code 7")
        #expect(lines[1] == "error at recognition: Wordy.silent, domain other, code 7")
        #expect(lines[2].hasPrefix("error at recognition: WordyStruct, domain "))
        #expect(lines[3] == "error at recognition: NSError, domain other, code 3")
        #expect(lines[4] == "error at recognition: NSError, domain other, code 4")
    }

    @Test func aSwiftErrorKeepsItsOwnDomainAndCaseName() {
        let broke = LoggedError(LogProbeError.broke(secrets[1]))
        #expect(broke.type == "LogProbeError" && broke.caseName == "broke")
        #expect(broke.domain == "ZclackTests.LogProbeError")
        #expect(LoggedError(LogProbeError.quiet).caseName == "quiet")
    }

    @Test func namesASystemError() {
        let logged = LoggedError(NSError(domain: NSOSStatusErrorDomain, code: -9878))
        #expect(logged.domain == NSOSStatusErrorDomain)
        #expect(logged.code == -9878)
        #expect(logged.caseName == nil)
    }

    @Test(arguments: [
        ("com.apple.coreaudio.avfaudio", "com.apple.coreaudio.avfaudio"),
        ("AVFoundationErrorDomain", "AVFoundationErrorDomain"),
        ("Own.Type", "Own.Type"),
        ("com.apple.two words", "other"),
        ("/Users/alex/ErrorDomain", "other"),
        ("Alex", "other"),
        (String(repeating: "a", count: 200) + "ErrorDomain", "other"),
    ])
    func onlySystemShapedDomainsPass(domain: String, expected: String) {
        #expect(LoggedError.safeDomain(domain, typeName: "Own.Type") == expected)
    }

    @Test func leavesOutCancellations() {
        let log = log()
        log.record(CancellationError(), at: .refinement)
        #expect(log.entries.isEmpty)
    }

    @Test func keepsTheLastHundred() {
        let log = log()
        for code in 0..<150 { log.record(NSError(domain: NSPOSIXErrorDomain, code: code), at: .hotkey) }
        #expect(log.entries.count == 100)
        #expect(log.entries.first?.event.line.hasSuffix("code 50") == true)
        #expect(log.entries.last?.event.line.hasSuffix("code 149") == true)
    }

    @Test(arguments: [
        (false, false, nil), (true, false, LogEvent.missedStopDeadline), (true, true, LogEvent.endMayBeMissing),
    ])
    func notesADictationThatRanOutOfTime(deadline: Bool, missing: Bool, expected: LogEvent?) {
        let log = log()
        log.record(DictationResult(
            text: secrets[0], outcome: .pasted, hitDeadline: deadline, failure: secrets[0],
            endMayBeMissing: missing))
        #expect(log.entries.map(\.event) == [expected].compactMap { $0 })
    }

    @Test func versionIsDigitsAndDotsOnly() {
        let log = log()
        log.started(AppVersion(info: ["CFBundleShortVersionString": "0.2.0", "CFBundleVersion": secrets[0]]))
        #expect(log.entries.map(\.event.line) == ["zclack 0.2.0 (?) started"])
    }
}
