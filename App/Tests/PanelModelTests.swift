import Foundation
import Testing
import ZclackCore
@testable import Zclack

/// `PanelModel`: what the panel shows, and the text that was not pasted (ADR-025).
extension AppModelTests {
    @Test func panelFadesOnlyForConfirmedText() {
        let live = TranscriptSnapshot(runs: [.init(text: "Hello world.", style: .confirmed), .init(text: "how", style: .tentative)])
        let moreLive = TranscriptSnapshot(runs: [.init(text: "Hello world.", style: .confirmed), .init(text: "how are", style: .tentative)])
        let cleaned = TranscriptSnapshot(runs: [.init(text: "Hello world.", style: .confirmed), .init(text: "How are you?", style: .confirmed)])
        #expect(TranscriptView.confirmedText(live) == "Hello world.")
        #expect(TranscriptView.confirmedText(live) == TranscriptView.confirmedText(moreLive))
        #expect(TranscriptView.confirmedText(cleaned) == "Hello world. How are you?")
    }

    @Test func transcriptTextJoinsRunsInOrder() {
        let snapshot = TranscriptSnapshot(runs: [.init(text: "Hello world.", style: .confirmed), .init(text: "how", style: .tentative)])
        #expect(String(TranscriptView.attributed(snapshot).characters) == "Hello world. how")
    }

    @Test func pastedTextShowsPastedThenHides() async {
        let inserter = FakeInserter(outcome: .pasted)
        let model = makeModel(inserter: inserter)
        await startAndHear(model)
        await model.stopDictation()
        #expect(inserter.texts == ["Hello world"])
        #expect(model.panel.state == .pasted)
        #expect(model.panel.hasPendingAutoHide)
        #expect(await eventually { model.panel.state == .hidden })
        #expect(panel.hides == 1)
    }

    @Test func voiceOverHearsTheOutcomeOnly() async {
        var spoken: [String] = []
        let model = makeModel(announce: { spoken.append($0) })
        await startAndHear(model)
        #expect(spoken.isEmpty) // the microphone would hear it
        await model.stopDictation()
        #expect(spoken == ["Pasted"])
        #expect(await eventually { model.panel.state == .hidden })
        #expect(spoken == ["Pasted"]) // hiding says nothing
    }

    @Test func secureInputKeepsTheTextWithoutAutoHide() async {
        let model = makeModel(inserter: FakeInserter(outcome: .blockedBySecureInput))
        await startAndHear(model)
        await model.stopDictation()
        guard case .kept = model.panel.state else {
            Issue.record("expected .kept, got \(model.panel.state)")
            return
        }
        #expect(!model.panel.hasPendingAutoHide)
        #expect(panel.shows.last == true) // interactive: Copy and Dismiss
        #expect(model.session.lastResult?.text == "Hello world")
    }

    @Test func copiedOnlyHidesByItselfAndExplainsWhy() async {
        let withoutAccessibility = makeModel(inserter: FakeInserter(outcome: .copiedOnly), accessibility: false)
        await startAndHear(withoutAccessibility)
        await withoutAccessibility.stopDictation()
        guard case .kept(let message) = withoutAccessibility.panel.state else {
            Issue.record("expected .kept, got \(withoutAccessibility.panel.state)")
            return
        }
        #expect(message == "Copied. Press ⌘V to paste.")
        #expect(withoutAccessibility.panel.hasPendingAutoHide)

        let keysHeld = makeModel(inserter: FakeInserter(outcome: .copiedOnly), accessibility: true)
        await startAndHear(keysHeld)
        await keysHeld.stopDictation()
        #expect(keysHeld.panel.state == .kept("Copied. Press ⌘V to paste. To paste automatically, release the hotkey sooner."))
    }

    /// A dictation must not start only to find the microphone off, with text waiting in the panel.
    @Test func unpastedTextSurvivesMicrophoneAccessBeingTurnedOff() async {
        var microphone = Permissions.Microphone.granted
        let model = makeModel(
            inserter: FakeInserter(outcome: .blockedBySecureInput),
            permissions: Permissions(probe: { .init(microphone: microphone, accessibility: true) }))
        await startAndHear(model)
        await model.stopDictation()
        #expect(model.panel.hasUnpastedText)
        microphone = .denied
        model.startDictation()
        #expect(model.session.phase == .idle)
        #expect(model.session.snapshot.text == "Hello world")
        #expect(model.panel.state == .kept(
            "Couldn't start: Microphone access is off. Your earlier text is still here."))
        #expect(setupWindow.isVisible)
        // With access back, the next dictation starts as usual.
        microphone = .granted
        await startAndHear(model)
        #expect(model.panel.state == .listening)
        await model.stopDictation()
    }

    // MARK: Text that was not pasted

    /// In press-to-start mode, a press meant to stop a dictation that has just failed starts a new
    /// one. The text must survive that.
    @Test func unpastedTextComesBackAfterTheNextDictation() async {
        var copied: [String] = []
        var fails = true
        let model = makeModel(
            copy: { copied.append($0) },
            makeRecognizer: { _, _ in ScriptedRecognizer(events: fails ? [Self.final("hello world")] : [], failsAfterEvents: fails) })
        model.hotkey.mode = .toggle
        model.startDictation()
        #expect(await eventually { model.session.phase == .idle })
        #expect(model.panel.unpastedText == "Hello world")
        fails = false
        model.hotkey.pressed()
        model.hotkey.released()
        #expect(model.panel.state == .listening)
        #expect(model.panel.snapshot.isEmpty) // the new dictation has the panel to itself
        await model.stopDictation()
        #expect(model.panel.state == .nothingHeard)
        #expect(await eventually { model.panel.state == .kept(PanelModel.earlierTextMessage) })
        #expect(model.panel.snapshot.text == "Hello world")
        #expect(model.panelContent?.showsCopy == true && model.panelContent?.showsTranscript == true)
        #expect(!model.panel.hasPendingAutoHide)
        #expect(panel.shows.last == true)
        #expect(model.canCopyLastDictation) // a dictation without words doesn't replace it either
        model.panel.copyText()
        #expect(copied == ["Hello world"])
        #expect(model.panel.state == .hidden && !model.panel.hasUnpastedText)
    }

    @Test func aPastedDictationLeavesTheEarlierTextWaiting() async {
        let inserter = FakeInserter(outcome: .blockedBySecureInput)
        let model = makeModel(inserter: inserter)
        await startAndHear(model)
        await model.stopDictation()
        inserter.outcome = .pasted
        await startAndHear(model)
        await model.stopDictation()
        #expect(model.panel.state == .pasted)
        #expect(model.panel.hasUnpastedText && !model.setup.canRelaunch)
        #expect(await eventually { model.panel.state == .kept(PanelModel.earlierTextMessage) })
        model.panel.dismiss()
        #expect(model.panel.state == .hidden && !model.panel.hasUnpastedText)
    }

    // MARK: Text that nothing took (ADR-027)

    @Test func textNothingTookStaysUntilSomethingReadsIt() async {
        let inserter = FakeInserter(outcome: .notTaken(nil))
        var spoken: [String] = []
        let model = makeModel(inserter: inserter, announce: { spoken.append($0) })
        await startAndHear(model)
        await model.stopDictation()
        #expect(model.panel.state == .kept("Nothing took the text. It is on the clipboard: press ⌘V where it should go."))
        #expect(!model.panel.hasPendingAutoHide)
        #expect(model.panel.unpastedText == "Hello world" && model.quitWarning == .unpastedText)
        #expect(model.panelContent?.showsCopy == true && model.panelContent?.showsAllow == false)
        inserter.onLateRead?() // the user pressed ⌘V, or the app was slow
        #expect(model.panel.state == .pasted)
        #expect(!model.panel.hasUnpastedText && model.quitWarning == nil)
        #expect(await eventually { model.panel.state == .hidden })
        #expect(spoken == ["Nothing took the text. It is on the clipboard: press ⌘V where it should go.", "Pasted"])
    }

    @Test func aLateReadLeavesTheNextDictationAlone() async {
        let inserter = FakeInserter(outcome: .notTaken(nil))
        let model = makeModel(inserter: inserter)
        await startAndHear(model)
        await model.stopDictation()
        await startAndHear(model)
        inserter.onLateRead?()
        #expect(model.panel.state == .listening)
        #expect(!model.panel.hasUnpastedText)
        inserter.outcome = .pasted
        await model.stopDictation()
        #expect(model.panel.state == .pasted)
        #expect(await eventually { model.panel.state == .hidden })
    }

    @Test func aLateReadTakesAwayOnlyItsOwnText() async {
        let inserter = FakeInserter(outcome: .blockedBySecureInput)
        let model = makeModel(inserter: inserter)
        await startAndHear(model)
        await model.stopDictation()
        inserter.outcome = .notTaken(nil)
        await startAndHear(model)
        await model.stopDictation()
        #expect(model.panel.unpastedText == "Hello world\n\nHello world")
        inserter.onLateRead?()
        #expect(model.panel.state == .pasted)
        #expect(await eventually { model.panel.state == .kept(PanelModel.earlierTextMessage) })
        #expect(model.panel.unpastedText == "Hello world")
        inserter.onLateRead?() // the other text was never on the clipboard
        #expect(model.panel.unpastedText == "Hello world")
    }

    @Test func anAppMacOSHoldsBackCanBeAllowedFromThePanel() async throws {
        let app = PasteTarget(name: "TextEdit", bundleIdentifier: "com.apple.TextEdit")
        for outcome in [InsertionOutcome.appNotAllowed(app), .notTaken(app)] {
            var asked: [String] = []
            let model = makeModel(
                inserter: FakeInserter(outcome: outcome),
                permissions: Permissions(
                    probe: { .init(microphone: .granted, accessibility: true, onlyChosenApps: true) },
                    requestPostEventAccess: {}, showManualGrant: {}, askAboutApp: { asked.append($0); return true }))
            model.permissions.refresh()
            await startAndHear(model)
            await model.stopDictation()
            #expect(model.panel.askableApp == app)
            #expect(model.panelContent?.showsAllow == true)
            #expect(asked.isEmpty) // never by itself
            TranscriptView(model: model).allowApp()
            #expect(asked == [app.bundleIdentifier])
            #expect(model.panelContent?.showsCopy == true) // the text is still there
            model.panel.dismiss()
            #expect(model.panel.askableApp == nil)
        }
    }

    // MARK: The old clipboard (ADR-027)

    @Test func aClipboardThatCanNotComeBackIsMentioned() async {
        let inserter = FakeInserter(outcome: .pasted)
        inserter.clipboardLoss = ClipboardLoss(reason: .tooBig, isPartial: false)
        let model = makeModel(inserter: inserter)
        for _ in 0..<2 {
            await startAndHear(model)
            await model.stopDictation()
            #expect(model.panel.state == .notice("Pasted. What you had copied is gone: it was too big to keep."))
        }
    }

    @Test func aLateReadMentionsTheClipboardToo() async {
        let inserter = FakeInserter(outcome: .notTaken(nil))
        inserter.clipboardLoss = ClipboardLoss(reason: .tooSlow, isPartial: true)
        let model = makeModel(inserter: inserter)
        await startAndHear(model)
        await model.stopDictation()
        inserter.onLateRead?()
        #expect(model.panel.state == .notice("Pasted. Only part of what you had copied comes back."))
        #expect(!model.panel.hasUnpastedText)
    }

    /// It is the same at every paste: once is enough.
    @Test func aClipboardMacOSKeepsClosedIsMentionedOnce() async {
        let inserter = FakeInserter(outcome: .pasted)
        inserter.clipboardLoss = ClipboardLoss(reason: .notAllowed, isPartial: false)
        let model = makeModel(inserter: inserter)
        await startAndHear(model)
        await model.stopDictation()
        #expect(model.panel.state
            == .notice("Pasted. What you had copied is gone: macOS doesn't let zclack read the clipboard."))
        await startAndHear(model)
        await model.stopDictation()
        #expect(model.panel.state == .pasted)
    }

    @Test func dismissingCopiedTextShowsTheEarlierTextAgain() async {
        let inserter = FakeInserter(outcome: .blockedBySecureInput)
        let model = makeModel(inserter: inserter)
        await startAndHear(model)
        await model.stopDictation()
        inserter.outcome = .copiedOnly
        await startAndHear(model)
        await model.stopDictation()
        #expect(model.panel.hasPendingAutoHide) // the copied text, which hides by itself
        model.panel.dismiss()
        #expect(model.panel.state == .kept(PanelModel.earlierTextMessage))
    }

    @Test func twoUnpastedTextsAreKeptTogether() async {
        var copied: [String] = []
        let model = makeModel(inserter: FakeInserter(outcome: .blockedBySecureInput), copy: { copied.append($0) })
        for _ in 0..<2 {
            await startAndHear(model)
            await model.stopDictation()
        }
        #expect(model.panel.snapshot.text == "Hello world\n\nHello world")
        model.panel.copyText()
        #expect(copied == ["Hello world\n\nHello world"])
    }

    // MARK: A dictation that fails to start

    private static let noMicrophone = "No microphone found. Connect one and try again."

    private static let keptAfterNoMicrophone = PanelModel.State.kept(
        "Couldn't start: \(noMicrophone) Your earlier text is still here.")

    @Test func aFailedStartKeepsBlockedText() async {
        var spoken: [String] = []
        let model = makeModel(inserter: FakeInserter(outcome: .blockedBySecureInput), announce: { spoken.append($0) })
        await startAndHear(model)
        await model.stopDictation()
        capture.failStarts()
        model.startDictation()
        #expect(model.panel.state == Self.keptAfterNoMicrophone)
        #expect(!model.panel.hasPendingAutoHide)
        #expect(panel.shows.last == true) // still Copy and Dismiss
        model.startDictation() // the reason does not pile up
        #expect(model.panel.state == Self.keptAfterNoMicrophone)
        #expect(model.session.snapshot.text == "Hello world")
    }

    @Test func aFailedStartKeepsTheTextOfAnEngineFailure() async {
        let model = makeModel(recognizer: ScriptedRecognizer(failsAfterEvents: true))
        model.startDictation()
        #expect(await eventually { model.session.phase == .idle })
        capture.failStarts()
        model.startDictation()
        #expect(model.panel.state == Self.keptAfterNoMicrophone)
        #expect(!model.panel.hasPendingAutoHide)
        #expect(model.session.snapshot.text == "Hello world")
    }

    @Test func noRecognizerKeepsBlockedText() async {
        var available = true
        let model = makeModel(
            inserter: FakeInserter(outcome: .blockedBySecureInput), hasRecognizer: { available })
        await startAndHear(model)
        await model.stopDictation()
        available = false
        model.startDictation()
        #expect(model.panel.state == .kept(
            "Couldn't start: Still loading. Try again in a few seconds. Your earlier text is still here."))
        #expect(!model.panel.hasPendingAutoHide)
    }

    @Test func copyAfterAFailedStartStillCopiesTheText() async {
        var copied: [String] = []
        let model = makeModel(inserter: FakeInserter(outcome: .blockedBySecureInput), copy: { copied.append($0) })
        await startAndHear(model)
        await model.stopDictation()
        capture.failStarts()
        model.startDictation()
        model.panel.copyText()
        #expect(copied == ["Hello world"])
        #expect(model.panel.state == .hidden)
    }

    @Test func aFailedStartWithoutKeptTextShowsTheReason() {
        capture.failStarts()
        let model = makeModel()
        model.startDictation()
        #expect(model.panel.state == .notice(Self.noMicrophone))
        #expect(model.panel.hasPendingAutoHide)
    }

    @Test func stillLoadingStaysForFourSeconds() {
        let model = makeModel(hasRecognizer: { false })
        model.startDictation()
        #expect(model.panel.state == .notice("Still loading. Try again in a few seconds."))
        #expect(model.panel.autoHideDelay == .seconds(4))
        #expect(model.panel.hasPendingAutoHide)
    }

    @Test func startingAgainWhilePastedKeepsThePanel() async throws {
        let model = makeModel()
        await startAndHear(model)
        await model.stopDictation()
        #expect(model.panel.state == .pasted)
        model.startDictation()
        try await Task.sleep(for: .milliseconds(1000))
        #expect(model.panel.state == .listening)
        #expect(panel.hides == 0)
        await model.stopDictation()
    }

    @Test func keptTextIsAnnouncedOnce() async {
        var spoken: [String] = []
        let model = makeModel(inserter: FakeInserter(outcome: .blockedBySecureInput), announce: { spoken.append($0) })
        await startAndHear(model)
        await model.stopDictation()
        try? await Task.sleep(for: .milliseconds(50))
        #expect(spoken == ["Not pasted: a password field is active."])
    }
}
