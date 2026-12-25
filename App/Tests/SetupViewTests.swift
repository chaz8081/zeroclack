import AppKit
import Carbon.HIToolbox
@preconcurrency import Speech
import SwiftUI
import Testing
@testable import Zclack

private func eventually(_ condition: @MainActor () -> Bool) async -> Bool {
    let clock = ContinuousClock()
    let end = clock.now + .seconds(3)
    while clock.now < end {
        if await condition() { return true }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return await condition()
}

/// The window `SetupWindowController` makes, but all but invisible, and never activating zclack.
@MainActor
private func show(_ model: AppModel) -> NSWindow {
    let window = NSWindow(contentViewController: NSHostingController(rootView: SetupView(model: model)))
    window.styleMask = [.titled, .closable]
    window.isReleasedWhenClosed = false
    window.alphaValue = 0.01
    window.ignoresMouseEvents = true
    window.orderFrontRegardless()
    return window
}

@MainActor
private func dismiss(_ window: NSWindow) {
    window.contentViewController = nil
    window.close()
}

/// Lets SwiftUI draw what changed.
private func settle() async throws { try await Task.sleep(for: .milliseconds(250)) }

@MainActor
@Suite struct SetupViewTests {
    /// The real content in a shown window, through every step. A window that follows its content's
    /// size must never be given a fractional or empty one, or AppKit resizes it without end.
    @Test func everyStepKeepsTheShownWindowStill() async throws {
        let world = SetupWorld(microphone: .notDetermined, paste: false, speech: .supported, hotkeyConflict: true)
        defer { world.cleanUp() }
        let model: AppModel = world.model
        await world.engines.prepareSpeechModel()
        let window = show(model)
        let loopGuard = try ResizeLoopGuard(window)
        defer {
            loopGuard.invalidate()
            dismiss(window)
        }
        try await settle()

        func check(_ name: String, _ step: SetupFlow.Step) async throws {
            try await settle()
            #expect(model.setup.flow.step == step, "\(name)")
            try #require(loopGuard.resizes == 0, "\(name): the window resized \(loopGuard.resizes) times")
            #expect(window.contentView?.frame.size == SetupView.size, "\(name)")
        }

        loopGuard.reset()
        try await check("microphone", .microphone)
        world.microphone = .denied
        model.permissions.refresh()
        try await check("microphone denied", .microphone)
        // From here the view itself moves the step: nothing below calls `updateSetup()`.
        world.microphone = .granted
        model.permissions.refresh()
        try await check("needs download", .speechModel)
        var download = Task { await world.engines.downloadSpeechModel() }
        try await check("downloading", .speechModel)
        world.speech.failDownload()
        await download.value
        try await check("failed", .speechModel)
        download = Task { await world.engines.downloadSpeechModel() }
        #expect(await eventually { world.engines.speechModel == .downloading })
        world.speech.finishDownload()
        await download.value
        try await check("speech model ready", .paste)
        model.setup.rememberStep(.paste)
        model.setup.skipPaste()
        try await check("try it, paste skipped", .tryIt)
        world.loginService.afterRegister = .requiresApproval
        model.loginItem.set(true)
        model.hotkey.inputSourceChanged() // the hotkey warning, the longest note
        try await check("approval needed and a hotkey warning", .tryIt)
        world.paste = true
        model.permissions.refresh()
        try await check("try it, with paste", .tryIt)
    }

    /// The last step is a real dictation: ⌘V lands in the field only if it has the focus.
    @Test func theTryItFieldHasTheFocusAndKeepsReturn() async throws {
        let world = SetupWorld(paste: false)
        defer { world.cleanUp() }
        let model: AppModel = world.model
        await world.engines.prepareSpeechModel()
        model.setup.show()
        let window = show(model)
        defer { dismiss(window) }
        try await settle()
        #expect(model.setup.flow.step == .paste)

        model.setup.skipPaste()
        #expect(model.setup.flow.step == .tryIt)
        #expect(await eventually { window.firstResponder is NSTextView })
        let field = try #require(window.firstResponder as? NSTextView)

        let key = try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
            context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
        #expect(!window.performKeyEquivalent(with: key)) // no default button takes it
        window.sendEvent(key)
        try await settle()
        #expect(field.string == "\n")
        #expect(model.setup.isUnfinished) // Done was not clicked
    }

    /// zclack pastes by sending ⌘V, which reaches the field only through an Edit menu.
    @Test func zclackCanBePastedInto() throws {
        func items(_ menu: NSMenu) -> [NSMenuItem] {
            menu.items.flatMap { [$0] + ($0.submenu.map(items) ?? []) }
        }
        let menu = try #require(NSApplication.shared.mainMenu)
        #expect(items(menu).contains {
            $0.action == #selector(NSText.paste(_:)) && $0.keyEquivalent == "v"
                && $0.keyEquivalentModifierMask == .command
        })
    }

    @Test func voiceOverHearsEachNewStepOnce() {
        let world = SetupWorld(microphone: .notDetermined, paste: false)
        defer { world.cleanUp() }
        let model: AppModel = world.model
        model.setup.show()
        #expect(world.announcements.isEmpty) // opening: VoiceOver reads the window itself
        world.microphone = .granted
        model.permissions.refresh()
        model.setup.update()
        model.setup.update() // the next poll
        #expect(world.announcements == ["Step 3 of 4: Let zclack paste for you"])
        model.setup.skipPaste()
        #expect(world.announcements.last == "Step 4 of 4: Try it")
        #expect(world.announcements.count == 2)
    }

    /// The last step's note for a hotkey that isn't registered must say what to do.
    @Test func aHotkeyErrorSaysWhereToFixIt() {
        let taken = HotkeyCenter.RegistrationError(status: OSStatus(eventHotKeyExistsErr))
        let other = HotkeyCenter.RegistrationError(status: -50)
        #expect(String(describing: taken) == "The hotkey is already in use by another app.")
        #expect(String(describing: other) == "The hotkey could not be registered.")
        #expect(TryItStep.hotkeyNote(error: String(describing: taken), warning: nil)
            == "The hotkey is already in use by another app. Choose another in Settings → General.")
        #expect(TryItStep.hotkeyNote(error: nil, warning: "A warning.") == "A warning.")
        #expect(TryItStep.hotkeyNote(error: nil, warning: nil) == nil)
    }

    @Test func aClosedSetupAnnouncesNothing() {
        let world = SetupWorld(microphone: .notDetermined, paste: false)
        defer { world.cleanUp() }
        world.microphone = .granted
        world.model.permissions.refresh()
        world.model.setup.update()
        #expect(world.announcements.isEmpty)
    }
}

/// The real window, all but invisible and never activating zclack.
@MainActor
@Suite struct SetupWindowControllerTests {
    private func controller(_ model: AppModel, shown: @escaping @MainActor (NSWindow) -> Void) -> SetupWindowController {
        SetupWindowController(model: model) { window in
            window.alphaValue = 0.01
            window.ignoresMouseEvents = true
            window.orderFrontRegardless()
            shown(window)
        }
    }

    @Test func whileInSystemSettingsTheWindowStaysAboveAndOnScreen() throws {
        let world = SetupWorld(paste: false)
        defer { world.cleanUp() }
        weak var shown: NSWindow?
        let controller = controller(world.model) { shown = $0 }
        controller.show()
        defer { controller.close() }
        let window = try #require(shown)
        let size = window.frame.size
        controller.setAside(true)
        #expect(window.level == .floating)
        #expect(window.frame.size == size)
        #expect(try #require(window.screen).visibleFrame.contains(window.frame))
        controller.setAside(false)
        #expect(window.level == .normal)
    }

    /// What was dictated into "Try it" must not be there the next time.
    @Test func aClosedWindowIsLetGoAndTheNextOneStartsClean() async throws {
        let world = SetupWorld()
        defer { world.cleanUp() }
        await world.engines.prepareSpeechModel()
        world.model.setup.update()
        // Weak: a closed window's content must be let go. AppKit may keep the window itself longer.
        weak var first: NSViewController?
        weak var latest: NSWindow?
        let controller = controller(world.model) { window in
            if first == nil { first = window.contentViewController }
            latest = window
        }
        controller.show()
        #expect(controller.isVisible && controller.isPolling)
        try await settle()
        do {
            let field = try #require(latest?.firstResponder as? NSTextView)
            field.insertText("my secret words", replacementRange: field.selectedRange())
        }
        latest?.setFrameOrigin(NSPoint(x: 120, y: 140))

        latest?.performClose(nil) // the close button
        #expect(!controller.isVisible && !controller.isPolling)
        #expect(await eventually { first == nil })

        controller.show()
        defer { controller.close() }
        #expect(controller.isVisible && controller.isPolling)
        try await settle()
        let field = try #require(latest?.firstResponder as? NSTextView)
        #expect(field.string.isEmpty)
        #expect(latest?.frame.origin == NSPoint(x: 120, y: 140)) // where the user left it
    }
}

/// Setup's Download and Try Again buttons, with Apple's speech model faked.
@MainActor
@Suite struct SetupSpeechModelTests {
    /// Clicks Download and lets the download fail.
    private func failADownload(_ world: SetupWorld) async {
        let model: AppModel = world.model
        let click = Task { await model.setup.downloadSpeechModel() }
        #expect(await eventually { world.speech.isDownloading })
        world.speech.failDownload()
        await click.value
        model.setup.update()
    }

    private func onTheSpeechStep(_ speech: AssetInventory.Status = .supported) async -> SetupWorld {
        let world = SetupWorld(speech: speech)
        await world.engines.prepareSpeechModel()
        world.model.setup.show()
        return world
    }

    @Test func oneTryAgainDownloadsAfterAFailedDownloadWithoutLeavingTheStep() async {
        let world = await onTheSpeechStep()
        defer { world.cleanUp() }
        let model: AppModel = world.model
        await failADownload(world)

        world.speech.holdStatus()
        let retry = Task { await model.setup.retrySpeechModel() }
        #expect(await eventually { world.engines.speechModel == .checking })
        model.setup.update()
        #expect(model.setup.flow.step == .speechModel)
        world.speech.release()

        #expect(await eventually { world.speech.isDownloading })
        #expect(world.speech.installCalls == 2)
        model.setup.update()
        world.speech.holdPrepare()
        world.speech.finishDownload()
        #expect(await eventually { world.engines.speechModel == .preparing })
        model.setup.update()
        #expect(model.setup.flow.step == .speechModel)
        #expect(world.announcements.isEmpty)
        world.speech.release()
        await retry.value
        model.setup.update()
        #expect(model.setup.flow.step == .tryIt)
        #expect(world.announcements == ["Step 4 of 4: Try it"])
    }

    /// Download is the consent: a failure the user never agreed to a download for stops there.
    @Test func tryAgainNeverDownloadsWithoutAClickOnDownload() async {
        let world = SetupWorld(speech: .installed)
        defer { world.cleanUp() }
        let model: AppModel = world.model
        world.speech.failPrepare()
        await world.engines.prepareSpeechModel()
        model.setup.show()
        #expect(model.setup.flow.step == .speechModel)

        world.speech.setStatus(.supported) // macOS no longer has it
        let retry = Task { await model.setup.retrySpeechModel() }
        #expect(await eventually { world.engines.speechModel == .needsDownload })
        try? await Task.sleep(for: .milliseconds(50))
        #expect(world.speech.installCalls == 0)
        world.speech.failDownload() // only so a wrong download can't hang the test
        await retry.value
    }

    @Test func theConsentDoesNotOutliveTheWindow() async {
        let world = await onTheSpeechStep()
        defer { world.cleanUp() }
        let model: AppModel = world.model
        await failADownload(world)
        model.setup.finish() // closes the window
        model.setup.show()

        let retry = Task { await model.setup.retrySpeechModel() }
        #expect(await eventually { world.engines.speechModel == .needsDownload })
        try? await Task.sleep(for: .milliseconds(50))
        #expect(world.speech.installCalls == 1)
        world.speech.failDownload()
        await retry.value
    }

    /// Run Setup Again… rebuilds an open window: a Download clicked before it no longer counts.
    @Test func theConsentDoesNotSurviveRunningSetupAgain() async {
        let world = await onTheSpeechStep()
        defer { world.cleanUp() }
        let model: AppModel = world.model
        await failADownload(world)
        model.setup.runAgain()

        let retry = Task { await model.setup.retrySpeechModel() }
        #expect(await eventually { world.engines.speechModel == .needsDownload })
        try? await Task.sleep(for: .milliseconds(50))
        #expect(world.speech.installCalls == 1)
        world.speech.failDownload()
        await retry.value
    }

    @Test func aFailureSaysOnceWhatFailed() async {
        let world = await onTheSpeechStep()
        defer { world.cleanUp() }
        await failADownload(world)
        #expect(world.engines.speechModel == .failed("Download failed: The network connection was lost."))

        let loading = SetupWorld(speech: .installed)
        defer { loading.cleanUp() }
        loading.speech.failPrepare()
        await loading.engines.prepareSpeechModel()
        #expect(loading.engines.speechModel == .failed("Loading failed: The network connection was lost."))
    }
}
