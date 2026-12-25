import Foundation
import Synchronization
import ZclackCore
import os

// The only place zclack writes a log (ADR-028). Nothing here takes text: a failure is a place
// from a fixed list and what can be said about an error without its words. PRIVACY.md lists
// every place, event and field, so keep the two in step.

/// Where a failure happened.
enum LogPlace: String, CaseIterable, Sendable {
    case microphoneStart = "microphone start"
    case microphoneRestart = "microphone restart"
    case microphoneAudio = "microphone audio"
    case recognition = "recognition"
    case speechModelDownload = "speech model download"
    case speechModelReservation = "speech model reservation"
    case speechModelLoad = "speech model loading"
    case refinement = "refinement"
    case hotkey = "hotkey"
    case history = "history"
    case modelImport = "model import"
    case modelRemoval = "model removal"
    case modelCheck = "model check"
    case loginItem = "login item"
    case restart = "restart"
}

/// What the log keeps of an error. Never its description, its `userInfo` or the values inside
/// an enum case: those can hold a path, a name or words from a dictation.
struct LoggedError: Equatable, Sendable {
    let type: String
    /// The enum case, without its associated values; nil for an error that is not a Swift enum.
    let caseName: String?
    let domain: String
    let code: Int

    init(_ error: any Error) {
        let kind = Swift.type(of: error)
        type = String(describing: kind)
        caseName = Self.enumCase(of: error)
        let bridged = error as NSError
        domain = Self.safeDomain(bridged.domain, typeName: String(reflecting: kind))
        code = bridged.code
    }

    /// The case's name, only where nothing the type says about itself can stand in for it. A case
    /// with values is named by its `Mirror` label. A case without values is named only if the
    /// type has no description of its own; otherwise the code still tells the case.
    private static func enumCase(of error: any Error) -> String? {
        guard !(error is any CustomReflectable) else { return nil }
        let mirror = Mirror(reflecting: error)
        guard mirror.displayStyle == .enum else { return nil }
        if let value = mirror.children.first { return value.label }
        let describesItself = error is any CustomStringConvertible || error is any CustomDebugStringConvertible
            || error is any TextOutputStreamable
        return describesItself ? nil : String(describing: error)
    }

    /// An error can make up its own domain, so only the shapes of real ones pass: the type's own
    /// name (what a Swift error gets), or an identifier that reads as a system domain.
    static func safeDomain(_ domain: String, typeName: String) -> String {
        if domain == typeName { return domain }
        let identifier = domain.utf8.count <= 100 && domain.allSatisfy {
            $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "_")
        }
        guard identifier, domain.hasPrefix("com.apple.") || domain.hasSuffix("ErrorDomain") else { return "other" }
        return domain
    }
}

/// zclack's version and build, read from the app. Digits and dots only.
struct AppVersion: Equatable, Sendable {
    let version: String
    let build: String

    init(info: [String: Any] = Bundle.main.infoDictionary ?? [:]) {
        func number(_ key: String) -> String {
            guard let value = info[key] as? String, !value.isEmpty, value.utf8.count <= 20,
                  value.allSatisfy({ $0.isASCII && ($0.isNumber || $0 == ".") })
            else { return "?" }
            return value
        }
        version = number("CFBundleShortVersionString")
        build = number("CFBundleVersion")
    }
}

enum LogEvent: Equatable, Sendable {
    case started(AppVersion)
    case failed(LogPlace, LoggedError)
    /// A dictation's stop deadline passed; unconfirmed audio used Apple's text.
    case missedStopDeadline
    /// The deadline passed with audio at the end that nothing had heard yet.
    case endMayBeMissing
    /// macOS doesn't let zclack paste into the app that was in front. Never which app that was.
    case pasteNotAllowed
    /// ⌘V was sent, and nothing read the text in time.
    case textNotTaken

    /// The line in macOS's log and in the diagnostics.
    var line: String {
        switch self {
        case .started(let app):
            "zclack \(app.version) (\(app.build)) started"
        case .failed(let place, let error):
            "error at \(place.rawValue): \(error.type)\(error.caseName.map { ".\($0)" } ?? ""), "
                + "domain \(error.domain), code \(error.code)"
        case .missedStopDeadline:
            "a dictation missed its stop deadline"
        case .endMayBeMissing:
            "the end of a dictation may be missing"
        case .pasteNotAllowed:
            "macOS did not allow a paste"
        case .textNotTaken:
            "nothing took a pasted text"
        }
    }
}

/// Writes events to macOS's log (subsystem dev.zclack.app) and keeps the last ones in memory
/// for the diagnostics. Callable from any thread.
final class ErrorLog: Sendable {
    struct Entry: Equatable, Sendable {
        let date: Date
        let event: LogEvent
    }

    /// The app's log. In a test run it only keeps the events in memory, so that test failures
    /// don't appear in this Mac's log.
    static let shared = ErrorLog(write: { event in
        if NSClassFromString("XCTestCase") == nil { ErrorLog.writeToSystemLog(event) }
    })
    /// How many events stay in memory.
    static let capacity = 100

    private let kept = Mutex<[Entry]>([])
    private let now: @Sendable () -> Date
    private let write: @Sendable (LogEvent) -> Void

    init(
        now: @escaping @Sendable () -> Date = { Date() },
        write: @escaping @Sendable (LogEvent) -> Void = ErrorLog.writeToSystemLog
    ) {
        self.now = now
        self.write = write
    }

    /// The last events, oldest first.
    var entries: [Entry] { kept.withLock { $0 } }

    func started(_ app: AppVersion = AppVersion()) {
        add(.started(app))
    }

    /// A cancellation is not a failure: zclack cancels work it no longer needs.
    func record(_ error: any Error, at place: LogPlace) {
        guard !(error is CancellationError) else { return }
        add(.failed(place, LoggedError(error)))
    }

    /// Notes a dictation that missed its stop deadline; records nothing about any other.
    func record(_ result: DictationResult) {
        if result.endMayBeMissing {
            add(.endMayBeMissing)
        } else if result.hitDeadline {
            add(.missedStopDeadline)
        }
    }

    /// Notes a text that did not arrive although zclack may paste; records nothing about any other.
    func record(_ outcome: InsertionOutcome) {
        switch outcome {
        case .appNotAllowed: add(.pasteNotAllowed)
        case .notTaken: add(.textNotTaken)
        case .pasted, .copiedOnly, .blockedBySecureInput: break
        }
    }

    private func add(_ event: LogEvent) {
        kept.withLock {
            $0.append(Entry(date: now(), event: event))
            if $0.count > Self.capacity { $0.removeFirst($0.count - Self.capacity) }
        }
        write(event)
    }

    /// Public, so the line can be read later: every part of it comes from the lists above.
    static func writeToSystemLog(_ event: LogEvent) {
        let logger = Logger(subsystem: "dev.zclack.app", category: "events")
        if case .started = event {
            logger.notice("\(event.line, privacy: .public)")
        } else {
            logger.error("\(event.line, privacy: .public)")
        }
    }
}
