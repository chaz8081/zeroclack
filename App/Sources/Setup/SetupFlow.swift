/// Which setup step to show. Pure: the app feeds it what macOS currently allows.
struct SetupFlow: Equatable {
    enum Step: String, CaseIterable {
        case microphone, speechModel, paste, tryIt

        var number: Int { Self.allCases.firstIndex(of: self)! + 1 }
    }

    struct Status: Equatable {
        var microphone: Bool
        /// False only when Apple's speech model needs the user or is downloading; true while it
        /// is being checked or loaded.
        var speechModel: Bool
        var paste: Bool
    }

    private(set) var step: Step
    /// zclack restarted to pick up the paste permission, and it is still off.
    private(set) var pasteStillOff: Bool
    private var skippedPaste = false

    /// `resuming`: the step stored by Restart zclack, if this launch came from it.
    init(status: Status, resuming: Step? = nil) {
        step = Self.first(status, skippedPaste: false)
        pasteStillOff = resuming == .paste && step == .paste
    }

    /// Something changed: go to the first step that still needs doing.
    mutating func update(_ status: Status) {
        step = Self.first(status, skippedPaste: skippedPaste)
        if step != .paste { pasteStillOff = false }
    }

    mutating func skipPaste(_ status: Status) {
        skippedPaste = true
        update(status)
    }

    private static func first(_ status: Status, skippedPaste: Bool) -> Step {
        if !status.microphone { return .microphone }
        if !status.speechModel { return .speechModel }
        if !status.paste && !skippedPaste { return .paste }
        return .tryIt
    }
}
