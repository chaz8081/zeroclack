import Foundation
import ZclackCore

/// What a failure report needs, as plain text the user can read before sharing it (ADR-028). It
/// takes values, so it can show nothing that is not passed in: no names of people, computers or
/// apps, no paths, no dictated text, no hotkey.
enum DiagnosticsReport {
    struct Machine: Equatable, Sendable {
        var macOSVersion: String
        var macOSBuild: String
        var model: String
        var chip: String
        var memoryBytes: UInt64

        static func current() -> Machine {
            let os = ProcessInfo.processInfo.operatingSystemVersion
            return Machine(
                macOSVersion: "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)",
                macOSBuild: sysctlString("kern.osversion"), model: sysctlString("hw.model"),
                chip: sysctlString("machdep.cpu.brand_string"), memoryBytes: ProcessInfo.processInfo.physicalMemory)
        }

        private static func sysctlString(_ name: String) -> String {
            var size = 0
            guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return "?" }
            var bytes = [UInt8](repeating: 0, count: size)
            guard sysctlbyname(name, &bytes, &size, nil, 0) == 0 else { return "?" }
            return String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
        }
    }

    struct Values {
        var app: AppVersion
        var machine: Machine
        var microphone: Permissions.Microphone
        var paste: Bool
        var speechModel: EngineHub.SpeechModel
        var refinement: EngineHub.Refinement
        var aiCleanupAvailability: EngineHub.AICleanup
        /// The copy each role loads from; nil if there is none.
        var parakeetCopy: ModelSource?
        var sileroCopy: ModelSource?
        var hotkeyMode: HotkeyMode
        var hotkeyRegistered: Bool
        /// macOS uses the same key combination.
        var hotkeyClashes: Bool
        var cleanUpText: Bool
        var aiCleanup: Bool
        var refinesWithParakeet: Bool
        var history: Bool
        var historyAudio: Bool
        var joinsDictations: Bool
        var events: [ErrorLog.Entry]
    }

    static func text(_ values: Values, timeZone: TimeZone = .current) -> String {
        let memory = values.machine.memoryBytes / (1 << 30)
        var lines = [
            "zclack \(values.app.version) (\(values.app.build))",
            "macOS \(values.machine.macOSVersion) (\(values.machine.macOSBuild))",
            "Mac: \(values.machine.model), \(values.machine.chip), \(memory) GB",
            "",
            "Permissions",
            "  Microphone: \(name(of: values.microphone))",
            "  Paste: \(yesNo(values.paste))",
            "",
            "Engines",
            "  Apple speech model: \(name(of: values.speechModel))",
            "  Parakeet refinement: \(name(of: values.refinement))",
            "  Apple Intelligence: \(name(of: values.aiCleanupAvailability))",
            "  Parakeet copy: \(values.parakeetCopy?.rawValue ?? "none")",
            "  Silero copy: \(values.sileroCopy?.rawValue ?? "none")",
            "",
            "Settings",
            "  Hotkey mode: \(values.hotkeyMode.rawValue)",
            "  Hotkey registered: \(yesNo(values.hotkeyRegistered))",
            "  Hotkey also used by macOS: \(yesNo(values.hotkeyClashes))",
            "  Clean up text: \(yesNo(values.cleanUpText))",
            "  AI cleanup: \(yesNo(values.aiCleanup))",
            "  Recognition: \(values.refinesWithParakeet ? "Apple and Parakeet" : "Apple only")",
            "  History: \(yesNo(values.history))",
            "  History audio: \(yesNo(values.historyAudio))",
            "  Join dictations: \(yesNo(values.joinsDictations))",
            "",
            "Recent events",
        ]
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = timeZone
        format.dateFormat = "yyyy-MM-dd HH:mm:ss"
        lines += values.events.isEmpty
            ? ["  none"] : values.events.map { "  \(format.string(from: $0.date))  \($0.event.line)" }
        return lines.joined(separator: "\n") + "\n"
    }

    private static func yesNo(_ value: Bool) -> String { value ? "yes" : "no" }

    // The states carry sentences for the interface, some built from a system's error text. Only
    // the case is reported.

    private static func name(of microphone: Permissions.Microphone) -> String {
        String(describing: microphone)
    }

    private static func name(of state: EngineHub.SpeechModel) -> String {
        switch state {
        case .unknown: "unknown"
        case .checking: "checking"
        case .needsDownload: "needs download"
        case .downloading: "downloading"
        case .unsupported: "unsupported"
        case .preparing: "preparing"
        case .ready: "ready"
        case .failed: "failed"
        }
    }

    private static func name(of state: EngineHub.Refinement) -> String {
        switch state {
        case .notStarted: "not started"
        case .preparing: "preparing"
        case .ready: "ready"
        case .unavailable: "unavailable"
        }
    }

    private static func name(of state: EngineHub.AICleanup) -> String {
        switch state {
        case .unknown: "unknown"
        case .available: "available"
        case .unavailable: "unavailable"
        }
    }
}
