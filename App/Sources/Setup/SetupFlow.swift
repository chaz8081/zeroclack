/// Which setup step to show. Pure: the app feeds it what macOS currently allows.
struct SetupFlow: Equatable {
    enum Step: String, CaseIterable {
        case microphone, speechModel, paste, tryIt

        var number: Int { Self.allCases.firstIndex(of: self)! + 1 }

        var title: String {
            switch self {
            case .microphone: "Let zclack hear you"
            case .speechModel: "Get Apple's speech model"
            case .paste: "Let zclack paste for you"
            case .tryIt: "Try it"
            }
        }
    }

    /// Apple's speech model, as far as the steps care.
    enum SpeechModel: Equatable {
        case ready
        /// Being checked or loaded, or not looked at yet.
        case working
        /// Needs a download or another try, is downloading, or this Mac can't have it.
        case needsUser
    }

    struct Status: Equatable {
        var microphone: Bool
        var speechModel: SpeechModel
        var paste: Bool
        /// `paste`, but only into the apps the user chose (macOS 27.3 or later).
        var onlyChosenApps = false
    }

    private(set) var step: Step
    /// zclack restarted to pick up the paste permission, and it is still off.
    private(set) var pasteStillOff: Bool
    /// On the paste step: zclack may paste into the apps the user chose, and waits for Continue.
    private(set) var onlyChosenApps: Bool
    private var skippedPaste = false

    /// `resuming`: the step stored by Restart zclack, if this launch came from it.
    init(status: Status, resuming: Step? = nil) {
        step = Self.first(status, after: nil, skippedPaste: false)
        onlyChosenApps = step == .paste && status.paste
        pasteStillOff = resuming == .paste && step == .paste && !status.paste
    }

    /// Something changed: go to the first step that still needs doing.
    mutating func update(_ status: Status) {
        step = Self.first(status, after: step, skippedPaste: skippedPaste)
        onlyChosenApps = step == .paste && status.paste
        if step != .paste || onlyChosenApps { pasteStillOff = false }
    }

    /// Skip, or Continue with only chosen apps.
    mutating func skipPaste(_ status: Status) {
        skippedPaste = true
        update(status)
    }

    /// Checking and loading don't hold setup up, so a launch doesn't stop there; but once on the
    /// speech model step, it stays until the model is ready, so a retry doesn't flash the next one.
    private static func first(_ status: Status, after current: Step?, skippedPaste: Bool) -> Step {
        if !status.microphone { return .microphone }
        if status.speechModel == .needsUser || (current == .speechModel && status.speechModel == .working) {
            return .speechModel
        }
        // With only chosen apps the step is not simply done: it says so, and the user goes on.
        if !status.paste || status.onlyChosenApps, !skippedPaste { return .paste }
        return .tryIt
    }
}
