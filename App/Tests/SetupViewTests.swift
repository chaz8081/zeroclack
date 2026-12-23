import AppKit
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
            #expect(model.setup.step == step, "\(name)")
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
        model.rememberSetupStep(.paste)
        model.skipPasteSetup()
        try await check("try it, paste skipped", .tryIt)
        world.loginService.afterRegister = .requiresApproval
        model.loginItem.set(true)
        model.inputSourceChanged() // the hotkey warning, the longest note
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
        model.showSetup()
        let window = show(model)
        defer { dismiss(window) }
        try await settle()
        #expect(model.setup.step == .paste)

        model.skipPasteSetup()
        #expect(model.setup.step == .tryIt)
        #expect(await eventually { window.firstResponder is NSTextView })
        let field = try #require(window.firstResponder as? NSTextView)

        let key = try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
            context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
        #expect(!window.performKeyEquivalent(with: key)) // no default button takes it
        window.sendEvent(key)
        try await settle()
        #expect(field.string == "\n")
        #expect(model.setupUnfinished) // Done was not clicked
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
        model.showSetup()
        #expect(world.announcements.isEmpty) // opening: VoiceOver reads the window itself
        world.microphone = .granted
        model.permissions.refresh()
        model.updateSetup()
        model.updateSetup() // the next poll
        #expect(world.announcements == ["Step 3 of 4: Let zclack paste for you"])
        model.skipPasteSetup()
        #expect(world.announcements.last == "Step 4 of 4: Try it")
        #expect(world.announcements.count == 2)
    }

    @Test func aClosedSetupAnnouncesNothing() {
        let world = SetupWorld(microphone: .notDetermined, paste: false)
        defer { world.cleanUp() }
        world.microphone = .granted
        world.model.permissions.refresh()
        world.model.updateSetup()
        #expect(world.announcements.isEmpty)
    }
}
