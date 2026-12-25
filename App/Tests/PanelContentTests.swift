import Accessibility
import Foundation
import Testing
import ZclackCore
@testable import Zclack

@Suite struct PanelContentTests {
    private func content(_ state: PanelModel.State, hasText: Bool = false, note: String? = nil) -> PanelContent? {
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
            (PanelModel.State.finishing, PanelContent.Symbol.spinner, "Finishing"),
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

    // MARK: macOS 27.3, text nothing took, and the old clipboard (ADR-027)

    private static let app = PasteTarget(name: "TextEdit", bundleIdentifier: "com.apple.TextEdit")

    @Test func anAppThatIsNotAllowedIsNamedAndCanBeAllowed() {
        var expected = PanelReport(
            state: .kept("macOS doesn't let zclack paste into TextEdit. Your text is copied: press ⌘V to paste it."),
            hideAfter: .seconds(20))
        expected.askableApp = Self.app
        #expect(report(.appNotAllowed(Self.app)) == expected)
        #expect(report(.appNotAllowed(Self.app), failure: "Speech recognition stopped unexpectedly.").state == .kept(
            "macOS doesn't let zclack paste into TextEdit. Your text is copied: press ⌘V to paste it. The end may be missing."))
    }

    @Test func textNothingTookStaysAndSaysWhereItIs() {
        var expected = PanelReport(
            state: .kept("Nothing took the text. It is on the clipboard: press ⌘V where it should go."), hideAfter: nil)
        expected.mayStillBeTaken = true
        #expect(report(.notTaken(nil)) == expected)
        let held = report(.notTaken(Self.app))
        #expect(held.askableApp == Self.app && held.mayStillBeTaken && held.hideAfter == nil)
        #expect(held.state == .kept(
            "Nothing took the text. It is on the clipboard: press ⌘V where it should go. "
                + "macOS may first want you to allow zclack in TextEdit."))
    }

    /// Whatever else went wrong, only a text that was read is called pasted.
    @Test func onlyTextThatWasReadIsCalledPasted() {
        let outcomes: [InsertionOutcome?] = [.copiedOnly, .appNotAllowed(Self.app), .notTaken(nil), .notTaken(Self.app),
                                             .blockedBySecureInput, nil]
        for outcome in outcomes {
            for (failure, interruption) in [(nil, nil), ("It failed.", nil), (nil, CaptureInterruption.inputLost)] {
                let state = report(outcome, failure: failure, interruption: interruption).state
                #expect(state != .pasted)
                #expect(state.announcement?.localizedCaseInsensitiveContains("pasted") != true
                    || state.announcement?.contains("Not pasted") == true, "\(state)")
            }
        }
    }

    @Test func aLostClipboardIsMentionedAfterThePaste() {
        func report(_ loss: ClipboardLoss, failure: String? = nil) -> PanelReport {
            PanelReport(result: DictationResult(text: "Hello", outcome: .pasted, hitDeadline: false, failure: failure),
                        canPaste: true, clipboardLoss: loss)
        }
        #expect(report(.init(reason: .tooSlow, isPartial: false)) == PanelReport(
            state: .notice("Pasted. What you had copied is gone: its app was too slow to hand it over."), hideAfter: .seconds(4)))
        #expect(report(.init(reason: .tooSlow, isPartial: true)).state
            == .notice("Pasted. Only part of what you had copied comes back."))
        #expect(report(.init(reason: .tooBig, isPartial: false), failure: "It failed.").state == .notice(
            "Your text was pasted, but the end may be missing. What you had copied is gone: it was too big to keep."))
    }

    @Test func onlyAKeptTextOffersToAllowTheApp() {
        func content(_ state: PanelModel.State) -> PanelContent? {
            PanelContent(state: state, hasText: true, stopHint: "", accuracyNote: nil, asksMacOS: true)
        }
        #expect(content(.kept("Nothing took the text."))?.showsAllow == true)
        #expect(content(.pasted)?.showsAllow == false)
        #expect(content(.listening)?.showsAllow == false)
        #expect(self.content(.kept("Copied."))?.showsAllow == false)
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

    @Test func deliveredTextSaysWhenTheEndMayBeMissing() {
        let failure = "Speech recognition stopped unexpectedly. Try again."
        #expect(report(.pasted, failure: failure) == PanelReport(
            state: .notice("Your text was pasted, but the end may be missing."), hideAfter: .seconds(5)))
        #expect(report(.pasted, failure: failure, interruption: .inputLost).state == .notice(
            "The microphone was disconnected, so dictation stopped. Your text was pasted, but the end may be missing."))
        #expect(report(.copiedOnly, failure: failure, canPaste: false) == PanelReport(
            state: .kept("Copied. Press ⌘V to paste. The end may be missing."), hideAfter: .seconds(10)))
        #expect(report(.blockedBySecureInput, failure: failure) == PanelReport(
            state: .kept("Not pasted: a password field is active. The end may be missing."), hideAfter: nil))
    }

    @Test func speechCutOffAtTheStopIsNotReportedAsPastedInFull() {
        func behind(_ outcome: InsertionOutcome?, text: String = "Hello") -> PanelReport {
            PanelReport(result: DictationResult(text: text, outcome: outcome, hitDeadline: true, failure: nil,
                                                endMayBeMissing: true), canPaste: true)
        }
        #expect(behind(.pasted) == PanelReport(
            state: .notice("Your text was pasted, but the end may be missing."), hideAfter: .seconds(5)))
        #expect(behind(.blockedBySecureInput).state
            == .kept("Not pasted: a password field is active. The end may be missing."))
        #expect(behind(nil, text: "").state
            == .notice("Speech recognition couldn't keep up, and your words were lost. Try again."))
        // Only pass 2 was late: nothing is missing.
        #expect(PanelReport(result: DictationResult(text: "Hello", outcome: .pasted, hitDeadline: true, failure: nil),
                            canPaste: true).state == .pasted)
    }

    @Test func aFailureWithoutDeliveredTextSaysWhatFailedOnce() {
        #expect(report(nil, text: "", failure: "Speech recognition stopped unexpectedly. Try again.")
            == PanelReport(state: .notice("Speech recognition stopped unexpectedly. Try again."), hideAfter: .seconds(5)))
    }

    @Test func anEngineFailureKeepsUnpastedText() {
        func failed(_ text: String) -> PanelReport {
            PanelReport(failed: DictationResult(text: text, outcome: nil, hitDeadline: false, failure: "No format."))
        }
        #expect(failed("Hello")
            == PanelReport(state: .kept("No format. Your text was not pasted."), hideAfter: nil))
        #expect(failed("") == PanelReport(state: .notice("No format."), hideAfter: .seconds(5)))
    }

    @Test @MainActor func announcementsDoNotWaitBehindOtherSpeech() {
        let speech = SystemCalls.speech("Pasted")
        #expect(String(speech.characters) == "Pasted")
        #expect(speech.accessibilitySpeechAnnouncementPriority == .high)
    }

    @Test func voiceOverHearsOutcomesButNotListening() {
        #expect(PanelModel.State.listening.announcement == nil)
        #expect(PanelModel.State.finishing.announcement == nil)
        #expect(PanelModel.State.pasted.announcement == "Pasted")
        #expect(PanelModel.State.notice("Oops.").announcement == "Oops.")
    }
}
