import Carbon.HIToolbox
import Foundation
import Testing
@testable import Zclack

/// `SetupModel` (ADR-018), as part of the app model.
extension AppModelTests {
    @Test func needsSetupIgnoresAccessibility() {
        func needsSetup(_ microphone: Permissions.Microphone, accessibility: Bool) -> Bool {
            let model = makeModel(microphone: microphone, accessibility: accessibility)
            model.permissions.refresh() // launch() does this in the app
            return model.setup.isNeeded
        }
        #expect(!needsSetup(.granted, accessibility: false))
        #expect(needsSetup(.denied, accessibility: true))
        #expect(needsSetup(.notDetermined, accessibility: true))
    }

    @Test func setupOpensUntilFinishedOnce() {
        let model = makeModel()
        model.permissions.refresh()
        #expect(!model.setup.isNeeded)
        #expect(model.setup.shouldOpen) // never finished
        model.setup.finish()
        #expect(!model.setup.shouldOpen)
        #expect(!makeModel().setup.isUnfinished) // remembered
    }

    @Test func aMissingPastePermissionNeverReopensFinishedSetup() {
        let model = makeModel(accessibility: false)
        model.permissions.refresh()
        model.setup.finish()
        #expect(!model.setup.shouldOpen)
    }

    @Test func chosenAppsKeepSetupAtThePasteStepButNeverReopenIt() {
        let world = SetupWorld(onlyChosenApps: true, hasAppChoice: true)
        defer { world.cleanUp() }
        #expect(!world.model.setup.isNeeded)
        world.model.setup.show()
        #expect(world.model.setup.flow.step == .paste)
        world.model.setup.skipPaste() // Continue
        #expect(world.model.setup.flow.step == .tryIt)
        world.model.setup.finish()
        #expect(!world.model.setup.shouldOpen)
        world.model.setup.runAgain() // Settings' Change…
        #expect(world.model.setup.flow.step == .paste)
    }

    @Test func voiceOverHearsThatChosenAppsAreAllowed() {
        let world = SetupWorld(paste: false, hasAppChoice: true)
        defer { world.cleanUp() }
        world.model.setup.show()
        world.paste = true
        world.onlyChosenApps = true // in System Settings
        for _ in 0..<2 {
            world.model.permissions.refresh()
            world.model.setup.update()
        }
        #expect(world.announcements == ["zclack may paste into the apps you chose."])
    }

    @Test func restartRemembersTheStepOnce() {
        let model = makeModel(accessibility: false)
        model.setup.rememberStep(.paste)
        let restarted = makeModel(accessibility: false)
        #expect(restarted.setup.takeRememberedStep() == .paste)
        #expect(restarted.setup.takeRememberedStep() == nil)
    }

    @Test func setupOpensOnItsOwnOncePerLaunch() {
        let model = makeModel()
        model.permissions.refresh()
        model.setup.openIfNeeded()
        #expect(setupWindow.shows == 1)
        setupWindow.close() // without finishing
        model.setup.openIfNeeded() // the speech model check ended
        #expect(setupWindow.shows == 1)
        model.setup.show() // the user asks
        #expect(setupWindow.shows == 2)
    }

    @Test func setupTheUserClosedIsNotReopened() {
        let model = makeModel()
        model.permissions.refresh()
        model.setup.show()
        setupWindow.close()
        model.setup.openIfNeeded()
        #expect(setupWindow.shows == 1)
    }

    @Test func setupWaitsForTheDictationToEnd() async {
        let model = makeModel()
        await startAndHear(model)
        model.setup.openIfNeeded()
        #expect(setupWindow.shows == 0)
        await model.stopDictation()
        #expect(await eventually { setupWindow.shows == 1 })
    }

    @Test func anOpenSetupKeepsItsStep() {
        let model = makeModel(accessibility: false)
        model.setup.show()
        #expect(model.setup.flow.step == .paste)
        model.setup.skipPaste()
        #expect(model.setup.flow.step == .tryIt)
        model.setup.show() // the menu, or a dictation that found something missing
        #expect(model.setup.flow.step == .tryIt)
        model.setup.update() // the window's poll
        #expect(model.setup.flow.step == .tryIt)
        model.setup.finish()
        #expect(!setupWindow.isVisible)
        model.setup.show() // opened anew: from the first step that isn't done
        #expect(model.setup.flow.step == .paste)
    }

    /// Settings' Allow… and Run Setup Again… go to what needs doing, even from a setup window
    /// left on "Try it" after a skip.
    @Test func runningSetupAgainLeavesASkippedStep() {
        var spoken: [String] = []
        let model = makeModel(accessibility: false, announce: { spoken.append($0) })
        model.setup.show()
        model.setup.skipPaste()
        spoken = []
        model.setup.runAgain()
        #expect(model.setup.flow.step == .paste && !model.setup.flow.pasteStillOff)
        #expect(setupWindow.shows == 2)
        #expect(spoken == ["Step 3 of 4: Let zclack paste for you"])
        model.setup.runAgain() // already there: nothing new to say
        #expect(spoken.count == 1)
    }

    @Test func runningSetupAgainKeepsSayingPasteIsStillOff() {
        let model = makeModel(accessibility: false)
        model.setup.show(resuming: .paste)
        model.setup.runAgain()
        #expect(model.setup.flow.pasteStillOff)
    }

    @Test func restartWaitsForTheDictationToEnd() async {
        var starts = 0
        let model = makeModel(accessibility: false, startNewInstance: {
            starts += 1
            return true
        })
        model.setup.show()
        await startAndHear(model)
        model.setup.relaunch()
        try? await Task.sleep(for: .milliseconds(50))
        #expect(starts == 0)
        #expect(model.setup.takeRememberedStep() == nil)
        await model.stopDictation()
        model.setup.relaunch()
        #expect(await eventually { starts == 1 })
    }

    @Test func restartWaitsForUnpastedText() async {
        var starts = 0
        let model = makeModel(
            inserter: FakeInserter(outcome: .blockedBySecureInput),
            startNewInstance: { starts += 1; return true })
        await startAndHear(model)
        await model.stopDictation()
        #expect(!model.setup.canRelaunch)
        model.setup.relaunch()
        #expect(model.session.snapshot.text == "Hello world")
        #expect(model.setup.takeRememberedStep() == nil)
        model.panel.dismiss()
        #expect(model.setup.canRelaunch)
        model.setup.relaunch()
        #expect(await eventually { starts == 1 })
    }

    /// Text zclack copied is on the clipboard, so a restart loses nothing.
    @Test func restartDoesNotWaitForCopiedText() async {
        let model = makeModel(inserter: FakeInserter(outcome: .copiedOnly), accessibility: false)
        await startAndHear(model)
        await model.stopDictation()
        #expect(!model.panel.hasUnpastedText && model.setup.canRelaunch)
    }

    /// The new copy takes a moment to start; words spoken meanwhile would be lost with this one.
    @Test func noDictationStartsWhileRestarting() {
        let model = makeModel(accessibility: false, startNewInstance: { true })
        model.setup.show()
        model.setup.relaunch()
        model.startDictation()
        #expect(model.session.phase == .idle)
    }

    @Test func turningOnPasteInSystemSettingsContinuesSetupWithoutARestart() async {
        var starts = 0
        var granted = false
        let model = makeModel(
            startNewInstance: { starts += 1; return true },
            permissions: Permissions(
                probe: { .init(microphone: .granted, accessibility: granted) },
                requestPostEventAccess: {}, showManualGrant: {}))
        model.setup.show()
        #expect(!model.setup.openedPasteSettings && !setupWindow.isAside)
        model.setup.openPasteSettings()
        #expect(model.setup.openedPasteSettings && setupWindow.isAside)
        #expect(model.setup.flow.step == .paste)
        granted = true
        model.permissions.refresh() // the window's poll
        model.setup.update()
        #expect(model.setup.flow.step == .tryIt)
        #expect(!setupWindow.isAside)
        #expect(starts == 0)
    }

    @Test func skippingPasteAfterOpeningSettingsBringsTheWindowBack() {
        let model = makeModel(accessibility: false)
        model.setup.show()
        model.setup.openPasteSettings()
        model.setup.skipPaste()
        #expect(!setupWindow.isAside)
        setupWindow.close()
        model.setup.show() // opened anew
        #expect(!model.setup.openedPasteSettings)
    }

    @Test func aFailedRestartSaysSoUntilTheNextTry() async {
        var starts = 0
        var spoken: [String] = []
        let model = makeModel(accessibility: false, announce: { spoken.append($0) }, startNewInstance: {
            starts += 1
            return false
        })
        model.setup.show()
        #expect(!model.setup.restartFailed)
        model.setup.relaunch()
        #expect(await eventually { model.setup.restartFailed })
        #expect(spoken == [SetupModel.restartFailure])
        model.setup.relaunch()
        #expect(!model.setup.restartFailed) // cleared by the next try
        #expect(await eventually { starts == 2 && model.setup.restartFailed })
    }

    @Test func launchCarriesOnAfterARestart() {
        let model = makeModel(accessibility: false)
        model.setup.finish() // the restart button works whether or not setup was finished
        model.setup.rememberStep(.paste)
        model.permissions.refresh()
        model.setup.openAtLaunch()
        #expect(setupWindow.shows == 1)
        #expect(model.setup.flow.step == .paste && model.setup.flow.pasteStillOff)
        setupWindow.close()
        model.setup.openAtLaunch() // the next launch
        #expect(setupWindow.shows == 1)
    }

    @Test func restartingLetsGoOfTheHotkeyBeforeTheNewCopyStarts() async {
        let shortcut = HotkeyCenter.Shortcut(
            keyCode: UInt32(kVK_F15), modifiers: UInt32(cmdKey | controlKey | optionKey))
        var freeAtStart: [Bool] = []
        var quits = 0
        let model = makeModel(
            accessibility: false,
            startNewInstance: {
                freeAtStart.append(self.isFree(shortcut))
                return true
            },
            quit: { quits += 1 })
        model.hotkey.changeShortcut(shortcut)
        model.hotkey.activate()
        defer { model.hotkey.deactivate() }
        model.setup.show()
        model.setup.relaunch()
        model.setup.relaunch() // a second click starts no second copy
        #expect(await eventually { quits == 1 })
        #expect(freeAtStart == [true])
        #expect(makeModel().setup.takeRememberedStep() == .paste) // left for the new copy
    }

    @Test func aRestartThatFailsForgetsTheStepAndKeepsTheHotkey() async {
        let shortcut = HotkeyCenter.Shortcut(
            keyCode: UInt32(kVK_F16), modifiers: UInt32(cmdKey | controlKey | optionKey))
        var starts = 0
        var quits = 0
        let model = makeModel(
            accessibility: false,
            startNewInstance: {
                starts += 1
                return false
            },
            quit: { quits += 1 })
        model.hotkey.changeShortcut(shortcut)
        model.hotkey.activate()
        defer { model.hotkey.deactivate() }
        model.setup.show()
        model.setup.relaunch()
        #expect(await eventually { starts == 1 && !isFree(shortcut) })
        #expect(model.setup.takeRememberedStep() == nil)
        #expect(quits == 0)
        model.setup.relaunch() // the button works again
        #expect(await eventually { starts == 2 && !isFree(shortcut) })
    }

    @Test func aMissingPastePermissionAloneOpensSetupAtThatStep() async {
        let hub = EngineHub(speechEngine: ScriptedSpeechModel(.installed),
                            aiAvailability: { .unavailable("Not in tests.") }, prewarmAI: {})
        await hub.prepareSpeechModel()
        let model = makeModel(engines: hub, accessibility: false)
        model.setup.show() // Settings' Allow… and Run Setup Again…
        #expect(model.setup.flow.step == .paste)

        let granted = makeModel(engines: hub)
        setupWindow.close()
        granted.setup.show()
        #expect(granted.setup.flow.step == .tryIt)
    }
}
