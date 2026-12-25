import Testing
@testable import Zclack

@Suite struct SetupFlowTests {
    private func status(_ microphone: Bool, _ speechModel: Bool, _ paste: Bool) -> SetupFlow.Status {
        SetupFlow.Status(microphone: microphone, speechModel: speechModel ? .ready : .needsUser, paste: paste)
    }

    private func working(_ microphone: Bool, paste: Bool = false) -> SetupFlow.Status {
        SetupFlow.Status(microphone: microphone, speechModel: .working, paste: paste)
    }

    @Test func checkingOrLoadingDoesNotHoldSetupUp() {
        #expect(SetupFlow(status: working(true)).step == .paste)
        #expect(SetupFlow(status: working(true, paste: true)).step == .tryIt)
        var flow = SetupFlow(status: status(false, false, false))
        flow.update(working(true)) // the microphone step was showing
        #expect(flow.step == .paste)
    }

    @Test func theSpeechModelStepStaysUntilTheModelIsReady() {
        var flow = SetupFlow(status: status(true, false, false))
        flow.update(working(true)) // Try Again, or the load after a download
        #expect(flow.step == .speechModel)
        flow.update(status(true, false, false))
        #expect(flow.step == .speechModel)
        flow.update(working(true))
        flow.update(status(true, true, false))
        #expect(flow.step == .paste)
    }

    @Test func startsAtTheFirstUnfinishedStep() {
        #expect(SetupFlow(status: status(false, false, false)).step == .microphone)
        #expect(SetupFlow(status: status(true, false, false)).step == .speechModel)
        #expect(SetupFlow(status: status(true, true, false)).step == .paste)
        #expect(SetupFlow(status: status(true, true, true)).step == .tryIt)
        #expect(SetupFlow(status: status(false, true, true)).step == .microphone)
    }

    @Test func movesOnAsStepsAreDone() {
        var flow = SetupFlow(status: status(false, false, false))
        flow.update(status(true, false, false))
        #expect(flow.step == .speechModel)
        flow.update(status(true, true, false))
        #expect(flow.step == .paste)
        flow.update(status(true, true, false)) // nothing changed
        #expect(flow.step == .paste)
    }

    @Test func skippingPasteLasts() {
        var flow = SetupFlow(status: status(true, true, false))
        flow.skipPaste(status(true, true, false))
        #expect(flow.step == .tryIt)
        flow.update(status(true, true, false))
        #expect(flow.step == .tryIt)
    }

    // MARK: Only chosen apps (macOS 27.3, ADR-027)

    private let chosen = SetupFlow.Status(microphone: true, speechModel: .ready, paste: true, onlyChosenApps: true)

    @Test func onlyChosenAppsDoNotFinishThePasteStepBySilence() {
        var flow = SetupFlow(status: status(true, true, false))
        #expect(!flow.onlyChosenApps)
        flow.update(chosen) // the first app was added; the user may be adding more
        #expect(flow.step == .paste && flow.onlyChosenApps)
        flow.skipPaste(chosen) // Continue
        #expect(flow.step == .tryIt && !flow.onlyChosenApps)
        flow.update(chosen)
        #expect(flow.step == .tryIt)
        #expect(SetupFlow(status: chosen).step == .paste) // Run Setup Again
    }

    @Test func allAppsFinishThePasteStep() {
        var flow = SetupFlow(status: chosen)
        flow.update(status(true, true, true))
        #expect(flow.step == .tryIt)
    }

    @Test func chosenAppsAfterARestartAreNotStillOff() {
        #expect(!SetupFlow(status: chosen, resuming: .paste).pasteStillOff)
        var flow = SetupFlow(status: status(true, true, false), resuming: .paste)
        #expect(flow.pasteStillOff)
        flow.update(chosen)
        #expect(flow.step == .paste && !flow.pasteStillOff)
    }

    @Test func aLostPermissionGoesBack() {
        var flow = SetupFlow(status: status(true, true, true))
        flow.update(status(false, true, true))
        #expect(flow.step == .microphone)
    }

    @Test func restartingForPasteContinuesOrSaysItIsStillOff() {
        let granted = SetupFlow(status: status(true, true, true), resuming: .paste)
        #expect(granted.step == .tryIt && !granted.pasteStillOff)
        let stillOff = SetupFlow(status: status(true, true, false), resuming: .paste)
        #expect(stillOff.step == .paste && stillOff.pasteStillOff)
        #expect(!SetupFlow(status: status(true, true, false)).pasteStillOff)
    }

    @Test func stepsAreNumbered() {
        #expect(SetupFlow.Step.allCases.map(\.number) == [1, 2, 3, 4])
    }

    @Test func stepsHaveTitles() {
        #expect(SetupFlow.Step.allCases.map(\.title)
            == ["Let zclack hear you", "Get Apple's speech model", "Let zclack paste for you", "Try it"])
    }
}
