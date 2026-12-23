import Testing
import ZclackCore
@testable import Zclack

@Suite struct PanelContentTests {
    private func content(_ state: AppModel.PanelState, hasText: Bool = false, note: String? = nil) -> PanelContent? {
        PanelContent(state: state, hasText: hasText, stopHint: "Release to paste", accuracyNote: note)
    }

    private func report(
        _ outcome: InsertionOutcome?, text: String = "Hello", failure: String? = nil,
        interruption: CaptureInterruption? = nil, canPaste: Bool = true
    ) -> PanelReport {
        PanelReport(result: DictationResult(text: text, outcome: outcome, hitDeadline: false, failure: failure,
                                            interruption: interruption), canPaste: canPaste)
    }

    @Test func hiddenShowsNothing() {
        #expect(content(.hidden) == nil)
    }

    @Test func listeningIsAPillUntilThereAreWords() throws {
        let pill = try #require(content(.listening, note: "Basic accuracy"))
        #expect(pill.shape == .pill && pill.symbol == .meter && pill.message == "Listening")
        #expect(pill.showsStop) // a dictation started from the menu must be stoppable right away
        let card = try #require(content(.listening, hasText: true, note: "Basic accuracy"))
        #expect(card.shape == .card && card.symbol == .meter && card.message == nil)
        #expect(card.showsTranscript && card.showsStop && card.stopHint == "Release to paste")
        #expect(card.accuracyNote == "Basic accuracy")
    }

    @Test func shortStatesArePillsWithoutText() throws {
        for (state, symbol, message) in [
            (AppModel.PanelState.finishing, PanelContent.Symbol.spinner, "Finishing"),
            (.pasted, .checkmark, "Pasted"),
            (.nothingHeard, .none, "Didn't catch that"),
        ] {
            let pill = try #require(content(state, hasText: true))
            #expect(pill.shape == .pill && pill.symbol == symbol && pill.message == message)
            #expect(!pill.showsTranscript && !pill.showsStop && !pill.showsCopy)
        }
    }

    @Test func keptTextOffersCopy() throws {
        let card = try #require(content(.kept("Copied. Press ⌘V to paste."), hasText: true))
        #expect(card.shape == .card && card.showsTranscript && card.showsCopy && !card.showsStop)
    }

    @Test func pastedAndNothingHeardAreShort() {
        #expect(report(.pasted) == PanelReport(state: .pasted, hideAfter: .milliseconds(800)))
        #expect(report(nil, text: "") == PanelReport(state: .nothingHeard, hideAfter: .milliseconds(1500)))
    }

    @Test func copiedSaysHowToPaste() {
        #expect(report(.copiedOnly, canPaste: false)
            == PanelReport(state: .kept("Copied. Press ⌘V to paste."), hideAfter: .seconds(10)))
        #expect(report(.copiedOnly).state
            == .kept("Copied. Press ⌘V to paste. To paste automatically, release the hotkey sooner."))
        #expect(report(.copiedOnly, interruption: .inputLost).state
            == .kept("The microphone was disconnected, so dictation stopped. Copied. Press ⌘V to paste."))
    }

    @Test func aPasswordFieldKeepsTheTextUntilDismissed() {
        #expect(report(.blockedBySecureInput)
            == PanelReport(state: .kept("Not pasted: a password field is active."), hideAfter: nil))
    }

    @Test func microphoneChangesSayWhatHappenedToTheText() {
        #expect(report(.pasted, interruption: .inputChanged).state
            == .notice("The microphone changed, so dictation stopped. Your text was pasted."))
        #expect(report(nil, text: "", interruption: .inputLost).state
            == .notice("The microphone was disconnected, so dictation stopped."))
    }

    @Test func anEngineFailureKeepsUnpastedText() {
        func failed(_ text: String) -> PanelReport {
            PanelReport(failed: DictationResult(text: text, outcome: nil, hitDeadline: false, failure: "No format."))
        }
        #expect(failed("Hello")
            == PanelReport(state: .kept("Dictation stopped: No format. Your text was not pasted."), hideAfter: nil))
        #expect(failed("") == PanelReport(state: .notice("Dictation stopped: No format."), hideAfter: .seconds(5)))
    }

    @Test func voiceOverHearsOutcomesButNotListening() {
        #expect(AppModel.PanelState.listening.announcement == nil)
        #expect(AppModel.PanelState.finishing.announcement == nil)
        #expect(AppModel.PanelState.pasted.announcement == "Pasted")
        #expect(AppModel.PanelState.notice("Oops.").announcement == "Oops.")
    }
}
