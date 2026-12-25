import Foundation
import Testing
import ZclackCore
@testable import Zclack

/// `DictationOptions`: the switches in Settings › Dictation.
extension AppModelTests {
    @Test func cleanupSettingsDefaultOnAndPersist() {
        let model = makeModel()
        #expect(model.options.cleanupRules)
        #expect(model.options.aiCleanup)
        model.options.cleanupRules = false
        model.options.aiCleanup = false
        let reloaded = makeModel()
        #expect(!reloaded.options.cleanupRules)
        #expect(!reloaded.options.aiCleanup)
    }

    @Test func joiningDictationsDefaultsOffAndPersists() {
        let joiner = FakeDesk().makeJoiner()
        let model = makeModel(joiner: joiner)
        #expect(!model.options.joinsDictations)
        #expect(!joiner.isEnabled)
        model.options.joinsDictations = true
        #expect(joiner.isEnabled)
        let reloaded = FakeDesk().makeJoiner(enabled: false)
        #expect(makeModel(joiner: reloaded).options.joinsDictations)
        #expect(reloaded.isEnabled)
    }

    @Test(arguments: [HotkeyMode.holdToTalk, .toggle])
    func onlyThePastedTextIsJoined(mode: HotkeyMode) async {
        let desk = FakeDesk()
        let joiner = desk.makeJoiner()
        let inserter = PasteInserter(pasteboard: desk.pasteboard, environment: desk, restoreDelay: .zero, joiner: joiner)
        let model = makeModel(inserter: inserter, joiner: joiner)
        model.options.joinsDictations = true
        model.hotkey.mode = mode
        for _ in 0..<2 {
            model.hotkey.pressed()
            if mode == .toggle {
                desk.typeKey()
                model.hotkey.released()
            }
            #expect(await eventually { !model.session.snapshot.text.isEmpty })
            if mode == .toggle { model.hotkey.pressed() }
            desk.typeKey()
            model.hotkey.released()
            #expect(await eventually { model.session.phase == .idle && model.panel.state == .pasted })
            await joiner.waitUntilSettled()
        }
        #expect(desk.pasted == ["Hello world", " Hello world"])
        #expect(model.session.lastResult?.text == "Hello world")
        await inserter.waitForPendingRestore()
        desk.pasteboard.releaseGlobally()
    }

    @Test func cleanupPipelineFollowsSettingsAndAvailability() {
        let hub = EngineHub(modelRoot: FileManager.default.temporaryDirectory, aiAvailability: { .available })
        hub.checkAICleanup(prewarm: false)
        let model = makeModel(engines: hub)
        #expect(model.options.makeCleanup(refines: true)?.rules == true)
        #expect(model.options.makeCleanup(refines: true)?.model != nil)
        model.options.aiCleanup = false
        #expect(model.options.makeCleanup(refines: true)?.model == nil)
        model.options.cleanupRules = false
        #expect(model.options.makeCleanup(refines: true) == nil)
    }

    @Test func unavailableAppleIntelligenceMeansRulesOnly() {
        let hub = EngineHub(modelRoot: FileManager.default.temporaryDirectory, aiAvailability: { .unavailable("off") })
        hub.checkAICleanup(prewarm: false)
        let model = makeModel(engines: hub)
        #expect(model.options.makeCleanup(refines: true)?.model == nil)
        #expect(model.options.makeCleanup(refines: true)?.rules == true)
    }

    @Test func appleIntelligenceLoadsOnlyWhenAICleanupIsOn() async {
        var prewarms = 0
        let hub = EngineHub(modelRoot: FileManager.default.temporaryDirectory,
                            aiAvailability: { .available }, prewarmAI: { prewarms += 1 })
        let model = makeModel(engines: hub, recognizer: ScriptedRecognizer(refines: true))
        model.options.aiCleanup = false
        model.options.checkAICleanup() // launch
        #expect(hub.aiCleanup == .available)
        #expect(prewarms == 0)
        await startAndHear(model)
        await model.stopDictation()
        #expect(prewarms == 0)

        model.options.aiCleanup = true // the Settings switch
        #expect(prewarms == 1)
        model.options.aiCleanup = true // unchanged: no reload
        #expect(prewarms == 1)
        model.options.checkAICleanup()
        #expect(prewarms == 2)
        await startAndHear(model) // the dictation uses the model
        #expect(prewarms == 3)
        await model.stopDictation()
    }

    @Test func appleOnlyDictationNeitherBuildsNorLoadsTheModel() async {
        // Without pass 2 there are no segments for the model to clean (ADR-010).
        var prewarms = 0
        var cleanersMade = 0
        let hub = EngineHub(modelRoot: FileManager.default.temporaryDirectory,
                            aiAvailability: { .available }, prewarmAI: { prewarms += 1 })
        hub.checkAICleanup(prewarm: false)
        let model = makeModel(
            engines: hub,
            makeRecognizer: { _, _ in ScriptedRecognizer(refines: false) },
            makeAICleaner: { cleanersMade += 1; return EchoCleaner() })
        #expect(model.options.aiCleanup)
        #expect(model.options.makeCleanup(refines: false)?.model == nil)
        #expect(model.options.makeCleanup(refines: false)?.rules == true)
        #expect(cleanersMade == 0)
        await startAndHear(model)
        await model.stopDictation()
        #expect(prewarms == 0)
        #expect(cleanersMade == 0)
    }

    @Test func aiCleanupToggleDoesNotLoadAnUnavailableModel() {
        var prewarms = 0
        let hub = EngineHub(modelRoot: FileManager.default.temporaryDirectory,
                            aiAvailability: { .unavailable("off") }, prewarmAI: { prewarms += 1 })
        let model = makeModel(engines: hub)
        model.options.aiCleanup = false
        model.options.aiCleanup = true
        model.options.checkAICleanup()
        #expect(prewarms == 0)
    }

    @Test func appleIntelligenceBecomingReadyIsPickedUpWithoutRestart() {
        let availability = AvailabilitySwitch()
        let hub = EngineHub(modelRoot: FileManager.default.temporaryDirectory,
                            aiAvailability: { availability.read() }, prewarmAI: {})
        hub.checkAICleanup(prewarm: false) // at launch
        let model = makeModel(engines: hub)
        #expect(model.options.makeCleanup(refines: true)?.model == nil)
        availability.isAvailable = true
        #expect(model.options.makeCleanup(refines: true)?.model != nil)
        #expect(hub.aiCleanup == .available)
    }

    @Test func cleanupOffInsertsTheRawText() async {
        let inserter = FakeInserter(outcome: .pasted)
        let model = makeModel(inserter: inserter)
        model.options.cleanupRules = false
        model.options.aiCleanup = false
        await startAndHear(model)
        await model.stopDictation()
        #expect(inserter.texts == ["hello world"])
    }

    @Test func speechModeDefaultsToParakeetAndPersists() {
        let model = makeModel()
        #expect(model.options.speechMode == .parakeet)
        model.options.speechMode = .appleOnly
        #expect(makeModel().options.speechMode == .appleOnly)
    }

    @Test func appleOnlyDictatesWithoutPass2() async {
        var refining: [Bool] = []
        let model = makeModel(makeRecognizer: { _, refine in
            refining.append(refine)
            return ScriptedRecognizer(refines: refine)
        })
        await startAndHear(model)
        await model.stopDictation()
        model.options.speechMode = .appleOnly
        await startAndHear(model)
        #expect(model.accuracyNote == nil)
        await model.stopDictation()
        #expect(refining == [true, false])
    }

    @Test func appleOnlyDoesNotLoadAppleIntelligence() {
        var prewarms = 0
        let hub = EngineHub(modelRoot: FileManager.default.temporaryDirectory,
                            aiAvailability: { .available }, prewarmAI: { prewarms += 1 })
        let model = makeModel(engines: hub)
        model.options.aiCleanup = false
        model.options.speechMode = .appleOnly
        model.options.aiCleanup = true // the toggle
        model.options.checkAICleanup() // launch
        #expect(hub.aiCleanup == .available)
        #expect(prewarms == 0)
        model.options.speechMode = .parakeet // AI cleanup is on: load it now
        #expect(prewarms == 1)
        model.options.aiCleanup = false
        model.options.speechMode = .appleOnly
        model.options.speechMode = .parakeet // AI cleanup is off: nothing to load
        #expect(prewarms == 1)
    }

    /// Settings moved between tabs; what is stored must not change.
    @Test func settingsKeepTheirPreferenceKeysAndValues() {
        store.set("toggle", forKey: "hotkeyMode")
        store.set(false, forKey: "cleanupRules")
        store.set(false, forKey: "aiCleanup")
        store.set("appleOnly", forKey: "speechMode")
        let model = makeModel()
        #expect(model.hotkey.mode == .toggle)
        #expect(!model.options.cleanupRules)
        #expect(!model.options.aiCleanup)
        #expect(model.options.speechMode == .appleOnly)
        model.hotkey.mode = .holdToTalk
        model.options.cleanupRules = true
        model.options.aiCleanup = true
        model.options.speechMode = .parakeet
        #expect(store.string(forKey: "hotkeyMode") == "holdToTalk")
        #expect(store.object(forKey: "cleanupRules") as? Bool == true)
        #expect(store.object(forKey: "aiCleanup") as? Bool == true)
        #expect(store.string(forKey: "speechMode") == "parakeet")
    }
}
