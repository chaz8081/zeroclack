import AppKit
import ApplicationServices
import ZclackCore

/// What macOS says about zclack's right to paste, which is the right to send ⌘V to other apps
/// (ADR-027). Each answer takes 2 to 10 ms, so ask only for those that matter. Faked in tests.
@MainActor
protocol PasteRights {
    /// zclack may send keys to every app. macOS keeps its first answer for as long as zclack runs
    /// (ADR-018), so both a "yes" and a "no" can be out of date.
    var coverEveryApp: Bool { get }
    /// Follows changes. Before macOS 27.3 it means every app, from then on at least one.
    var coverSomeApp: Bool { get }
    /// macOS 27.3's answer about one app; nil before, when there was no such question.
    func cover(_ bundleIdentifier: String) -> Bool?
    /// macOS 27.3's answer about all apps at once; nil before.
    var coverAllByName: Bool? { get }
}

/// Where zclack may paste, as far as macOS says.
enum PasteScope: Equatable {
    case nowhere
    /// Only into the apps the user chose (macOS 27.3 or later).
    case chosenApps
    case everyApp
}

extension PasteRights {
    /// Asks macOS as little as possible: this is read at every stop.
    var scope: PasteScope {
        if coverEveryApp { return .everyApp }
        guard coverSomeApp else { return .nowhere }
        return coverAllByName == false ? .chosenApps : .everyApp
    }
}

/// Whether to send ⌘V to the app in front.
enum PasteDecision: Equatable {
    case paste
    /// zclack may not paste anywhere: only copy.
    case copy
    /// zclack may paste, but not into this app: only copy, and say so.
    case appNotAllowed(PasteTarget)

    /// `answer` is macOS's about one app, nil if it has none (before 27.3). It isn't asked for when
    /// it can't change anything.
    ///
    /// macOS 27.3.1 answered an app in the sandbox correctly, but only a few cases have been tried, so
    /// no answer is trusted alone. A wrong "yes", or none, shows after ⌘V, when nothing reads the
    /// text. A wrong "no" would stop zclack from ever pasting, so it doesn't count against the right
    /// to every app.
    static func make(
        everyApp: Bool, someApp: @autoclosure () -> Bool, frontApp: PasteTarget?, answer: (String) -> Bool?
    ) -> PasteDecision {
        if everyApp { return .paste }
        guard let frontApp, let allowed = answer(frontApp.bundleIdentifier) else {
            return someApp() ? .paste : .copy
        }
        if allowed { return .paste }
        return someApp() ? .appNotAllowed(frontApp) : .copy
    }
}

extension PasteDecision {
    /// Nothing took the text after ⌘V: may macOS want the user's permission for this app first? For
    /// a chosen app it may: "Ask First", the default, drops ⌘V until the user has agreed. Not if
    /// zclack may control every app, and not before macOS 27.3, which gives no answer.
    static func mayNeedPermission(everyApp: Bool, answer: Bool?) -> Bool {
        guard let answer else { return false }
        return !(everyApp && answer)
    }
}

struct SystemPasteRights: PasteRights {
    var coverEveryApp: Bool { CGPreflightPostEventAccess() }
    var coverSomeApp: Bool { AXIsProcessTrusted() }
    var coverAllByName: Bool? {
        Self.constant("kAXTrustedCheckTargetAllApplications").flatMap { Self.isTrusted(for: $0) }
    }
    func cover(_ bundleIdentifier: String) -> Bool? { Self.isTrusted(for: bundleIdentifier as CFString) }

    /// Asks macOS to put its own question to the user: may zclack control this app? The question
    /// comes later, and macOS doesn't say whether it did. False if this macOS has none (before 27.3).
    static func ask(about bundleIdentifier: String) -> Bool {
        guard let prompt = constant("kAXTrustedCheckOptionPrompt") else { return false }
        return isTrusted(for: bundleIdentifier as CFString, options: [prompt: kCFBooleanTrue]) != nil
    }

    private static func isTrusted(for app: CFString, options: [CFString: CFTypeRef] = [:]) -> Bool? {
        guard let target = constant("kAXTrustedCheckOptionTargetBundleIdentifier") else { return nil }
        return AXIsProcessTrustedWithOptions(options.merging([target: app]) { $1 } as CFDictionary)
    }

    /// A string constant of macOS by its name. Those new in 27.3 are looked up while zclack runs: it
    /// is also built with the 27.2 SDK and runs on older macOS, and neither has them.
    static func constant(_ name: String) -> CFString? {
        let anyLibrary = UnsafeMutableRawPointer(bitPattern: -2) // RTLD_DEFAULT
        return dlsym(anyLibrary, name)?.assumingMemoryBound(to: Unmanaged<CFString>?.self).pointee?.takeUnretainedValue()
    }
}
