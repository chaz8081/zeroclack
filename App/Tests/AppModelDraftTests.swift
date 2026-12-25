import AppKit
import Testing
import ZclackCore
@testable import Zclack

/// The draft as the app drives it (ADR-029), with the app model's fakes.
@MainActor
@Suite final class AppModelDraftTests {
    typealias Fake = AppModelTests

    private let suiteName = "dev.zclack.tests.model-draft.\(UUID().uuidString)"
    private lazy var defaults = UserDefaults(suiteName: suiteName)!
    private let root = FileManager.default.temporaryDirectory.appending(path: "zclack-model-draft-\(UUID().uuidString)")
    private var folder: URL { root.appending(path: "draft/Draft.noindex") }
    private var file: URL { folder.appending(path: "Draft.json") }
    private let capture = Fake.FakeCapture()
    /// What macOS says about secure input, and the microphone permission.
    private var isSecure = false
    private var microphone = Permissions.Microphone.granted

    deinit {
        UserDefaults().removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: root)
    }

    private func makeModel(
        on: Bool = true, heard: String = "hunter2", fails: Bool = false,
        inserter: (any TextInserter)? = nil
    ) -> AppModel {
        let draft = DraftStore(defaults: defaults, folder: folder)
        if on { draft.setEnabled(true) }
        let recognizer = Fake.ScriptedRecognizer(events: [Fake.final(heard)], failsAfterEvents: fails)
        let model = AppModel(
            defaults: defaults,
            engines: EngineHub(aiAvailability: { .unavailable("Not in tests.") }, prewarmAI: {}),
            models: ModelLibrary(storeRoot: root.appending(path: "models"), defaults: defaults),
            permissions: Permissions(probe: { [unowned self] in
                .init(microphone: self.microphone, accessibility: true)
            }),
            capture: capture,
            inserter: inserter ?? Fake.FakeInserter(outcome: .pasted),
            makeRecognizer: { _, _ in recognizer },
            makePanel: { _ in Fake.FakePanel() },
            history: HistoryStore(defaults: defaults, folder: root.appending(path: "History.noindex")),
            draft: draft,
            loginItem: LoginItem(service: SetupLoginItem(), appURL: URL(filePath: "/Applications/Zclack.app")),
            makeSetupWindow: { _ in Fake.FakeSetupWindow() },
            system: SystemCalls(
                shortcutConflict: { _ in false }, takenCharacter: { _ in nil }, announce: { _ in }, copy: { _ in },
                startNewInstance: { false }, quit: {},
                isSecureInputActive: { [unowned self] in self.isSecure }))
        model.permissions.refresh()
        return model
    }

    private func wait(until done: () -> Bool) async throws {
        for _ in 0..<600 where !done() { try await Task.sleep(for: .milliseconds(5)) }
        try #require(done())
    }

    private func saved() -> String? {
        guard let data = try? Data(contentsOf: file) else { return nil }
        return (try? JSONDecoder().decode(DraftRecord.self, from: data))?.text.lowercased()
    }

    /// Whether any file the test's model wrote holds `word`.
    private func onDisk(_ word: String) -> Bool {
        let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? []
        return files.contains {
            (try? Data(contentsOf: $0)).map { String(decoding: $0, as: UTF8.self).lowercased().contains(word) } == true
        }
    }

    /// Starts a dictation and waits until its text is in the panel.
    private func start(_ model: AppModel) async throws {
        model.startDictation()
        try await wait { !model.session.snapshot.isEmpty }
    }

    /// A dictation whose recognizer fails: its text stays in the panel.
    private func leaveUnpasted(_ model: AppModel) async throws {
        model.startDictation()
        try await wait { model.panel.hasUnpastedText }
    }

    /// What a launch does, again until the model before has let go of the draft.
    private func offer(_ model: AppModel) async throws {
        for _ in 0..<600 where !model.panel.hasUnpastedText {
            model.offerDraft()
            try await Task.sleep(for: .milliseconds(5))
        }
        try #require(model.panel.hasUnpastedText)
    }

    /// The next launch: the model before is gone, and with it its hold on the draft.
    private func relaunched(after model: inout AppModel?) async throws -> AppModel {
        model = nil
        let next = makeModel(on: false)
        try await offer(next)
        return next
    }

    /// AppKit reads promised clipboard text while it terminates. That is not a paste.
    @Test func quittingKeepsTheDraftOfTextNothingTook() async throws {
        let pasteboard = NSPasteboard(name: .init("dev.zclack.tests.\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        let environment = FakeEnvironment(pasteboard: pasteboard)
        environment.takesText = false
        let model = makeModel(inserter: PasteInserter(
            pasteboard: pasteboard, environment: environment, readDeadline: .milliseconds(20),
            lateReadLimit: .seconds(5), log: ErrorLog(write: { _ in })))
        try await start(model)
        await model.stopDictation()
        #expect(saved() == "hunter2")

        let delegate = AppDelegate()
        delegate.model = model
        #expect(delegate.applicationShouldTerminate(NSApplication.shared) == .terminateNow)
        // What AppKit then does.
        #expect(pasteboard.string(forType: .string)?.lowercased() == "hunter2")

        #expect(saved() == "hunter2")
        #expect(model.panel.hasUnpastedText)
        #expect(pasteboard.types?.contains(PasteInserter.transientType) == false)
    }

    /// Gone again before the stop, so nothing blocks the paste.
    @Test(arguments: [true, false]) func aPasswordFieldInTheMiddleKeepsTheDictationOutOfHistory(draftOn: Bool) async throws {
        let model = makeModel(on: draftOn)
        model.history.setEnabled(true)
        try await start(model)
        isSecure = true
        try await Task.sleep(for: .milliseconds(300))
        isSecure = false
        await model.stopDictation()
        #expect(model.history.items.isEmpty)

        // The next dictation is saved again.
        try await start(model)
        await model.stopDictation()
        #expect(model.history.items.count == 1)
    }

    @Test func textReplacedBeforeAnyoneReadItIsNotSaidToBeOnTheClipboard() async throws {
        let pasteboard = NSPasteboard(name: .init("dev.zclack.tests.\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        let environment = FakeEnvironment(pasteboard: pasteboard)
        environment.takesText = false
        environment.onPaste = { pasteboard.writeLocal(string: "something else") }
        let model = makeModel(inserter: PasteInserter(
            pasteboard: pasteboard, environment: environment, readDeadline: .milliseconds(20),
            log: ErrorLog(write: { _ in })))
        try await start(model)
        await model.stopDictation()

        #expect("\(model.panel.state)".contains("Something else is on the clipboard now"))
        #expect(!"\(model.panel.state)".contains("It is on the clipboard"))
        #expect(model.panel.unpastedText?.lowercased() == "hunter2")
    }

    @Test func offByDefaultNoFileAndNoFolder() async throws {
        let model = makeModel(on: false)
        model.offerDraft()
        try await start(model)
        try await Task.sleep(for: .milliseconds(250))
        await model.stopDictation()
        let failing = makeModel(on: false, fails: true)
        try await leaveUnpasted(failing)
        #expect(failing.quitWarning == .unpastedText)
        failing.panel.dismiss()
        #expect(!model.draft.isEnabled)
        #expect(!FileManager.default.fileExists(atPath: folder.deletingLastPathComponent().path))
    }

    @Test(arguments: [false, true])
    func deliveredTextLeavesNothing(copied: Bool) async throws {
        let model = makeModel(inserter: Fake.FakeInserter(outcome: copied ? .copiedOnly : .pasted))
        try await start(model)
        try await wait { saved() == "hunter2" }
        #expect(model.quitWarning == .dictatingWithDraft)
        await model.stopDictation()
        #expect(!onDisk("hunter2"))
    }

    @Test(arguments: ["at the start", "in the middle", "at the stop", "when recognition fails"])
    func aPasswordFieldLeavesNothingOnDisk(when: String) async throws {
        let fails = when == "when recognition fails"
        let inserter = Fake.FakeInserter(outcome: .blockedBySecureInput)
        let model = makeModel(fails: fails, inserter: inserter)
        isSecure = when == "at the start" || fails
        inserter.isSecureInputActive = fails
        if fails {
            try await leaveUnpasted(model)
        } else {
            try await start(model)
            if when == "in the middle" {
                try await wait { saved() != nil }
                isSecure = true
                try await wait { saved() == nil }
                isSecure = false
                try await Task.sleep(for: .milliseconds(250))
                #expect(!onDisk("hunter2"))
                #expect(model.quitWarning == .dictating)
            }
            if when == "at the stop" { isSecure = true }
            await model.stopDictation()
        }
        #expect(model.panel.hasUnpastedText)
        #expect(!onDisk("hunter2"))
        #expect(model.quitWarning == .unpastedText)
    }

    @Test func aDictationEndedForTheMicrophonePermissionLeavesNothing() async throws {
        let model = makeModel()
        microphone = .denied // granted as far as zclack knows until it looks again
        model.startDictation()
        try await wait { model.session.phase == .idle && model.panel.state != .listening }
        #expect(saved() == nil)
    }

    @Test func unpastedTextSurvivesARestartAndIsOfferedOnce() async throws {
        var model: AppModel? = makeModel(fails: true)
        try await leaveUnpasted(model!)
        #expect(saved() == "hunter2")
        #expect(model!.quitWarning == .unpastedTextInDraft)
        model = nil

        let inserter = Fake.FakeInserter(outcome: .pasted)
        var next: AppModel? = makeModel(on: false, inserter: inserter)
        try await offer(next!)
        #expect(next!.panel.unpastedText?.lowercased() == "hunter2")
        #expect(next!.panel.snapshot.text.lowercased() == "hunter2")
        guard case .kept = next!.panel.state else {
            Issue.record("not offered")
            return
        }
        #expect(!next!.panel.hasPendingAutoHide)
        #expect(inserter.texts.isEmpty)
        next!.panel.copyText()
        #expect(!onDisk("hunter2"))
        next = nil

        let third = makeModel(on: false)
        third.offerDraft()
        #expect(!third.panel.hasUnpastedText)
        #expect(third.panel.state == .hidden)
    }

    // MARK: Text that nothing took (ADR-027)

    @Test func textNothingTookIsInTheDraftUntilItIsTaken() async throws {
        let inserter = Fake.FakeInserter(outcome: .notTaken(nil))
        let model = makeModel(inserter: inserter)
        try await start(model)
        await model.stopDictation()
        #expect(saved() == "hunter2")
        #expect(model.quitWarning == .unpastedTextInDraft)
        inserter.onLateRead?()
        #expect(!onDisk("hunter2"))
        #expect(model.quitWarning == nil)
    }

    /// The panel keeps the text from the password field. The late read must not bring it into the draft.
    @Test func aLateReadPutsNoTextFromAPasswordFieldOnDisk() async throws {
        let inserter = Fake.FakeInserter(outcome: .blockedBySecureInput)
        let model = makeModel(inserter: inserter)
        try await start(model)
        await model.stopDictation()
        #expect(!onDisk("hunter2"))
        inserter.outcome = .notTaken(nil)
        try await start(model)
        await model.stopDictation()
        #expect(saved() == "hunter2") // the second one
        #expect(model.quitWarning == .unpastedText) // the first one would be lost
        inserter.onLateRead?()
        #expect(!onDisk("hunter2"))
        #expect(model.panel.unpastedText?.lowercased() == "hunter2")
    }

    @Test func aDraftFromBeforeWaitsThroughTheNextDictation() async throws {
        var model: AppModel? = makeModel(heard: "earlier", fails: true)
        try await leaveUnpasted(model!)
        let next = try await relaunched(after: &model)
        try await start(next)
        try await wait { saved() == "earlier\n\nhunter2" }
        await next.stopDictation()
        #expect(saved() == "earlier")
        next.panel.leaveMessage() // "Pasted" is over: the earlier text is shown again
        next.panel.dismiss()
        #expect(saved() == nil)
    }

    @Test func turningTheSwitchOffRemovesEverything() async throws {
        let model = makeModel()
        try await start(model)
        try await wait { saved() != nil }
        model.draft.setEnabled(false)
        #expect(!FileManager.default.fileExists(atPath: folder.path))
        try await Task.sleep(for: .milliseconds(250))
        #expect(model.quitWarning == .dictating)
        await model.stopDictation()
        #expect(!FileManager.default.fileExists(atPath: folder.path))
    }

    @Test func textThatWaitedBeforeTheSwitchWasOnIsNotPromisedBack() async throws {
        let model = makeModel(on: false, fails: true)
        try await leaveUnpasted(model)
        model.draft.setEnabled(true)
        #expect(model.quitWarning == .unpastedText)
        #expect(!onDisk("hunter2"))
    }

    @Test(arguments: [QuitWarning.dictatingWithDraft, .unpastedTextInDraft])
    func theAlertSaysTheTextComesBack(warning: QuitWarning) {
        #expect(warning.message.contains("the next time it opens"))
        let buttons = warning.makeAlert().buttons
        #expect(buttons.first?.keyEquivalent == "\r")
        #expect(buttons.last?.hasDestructiveAction == false)
    }
}
