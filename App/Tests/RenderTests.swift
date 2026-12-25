import AppKit
import Carbon.HIToolbox
@preconcurrency import Speech
import SwiftUI
import Testing
import ZclackCore
@testable import Zclack

/// Draws the app's screens to PNG attachments for a visual check. Off unless asked for:
/// `Tools/ci/render-screens.sh`.
@MainActor
@Suite(.enabled(if: ProcessInfo.processInfo.environment["ZCLACK_RENDER"] == "1"))
struct RenderTests {
    static func png(
        _ view: some View, dark: Bool, margin: CGFloat = 24, background: Color = Color(nsColor: .windowBackgroundColor)
    ) throws -> Data {
        let host = NSHostingView(rootView: view.padding(margin).background(background))
        host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let window = NSWindow(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = host.appearance
        window.contentView = host
        window.setContentSize(host.fittingSize)
        host.layoutSubtreeIfNeeded()
        let image = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: image)
        return try #require(image.representation(using: .png, properties: [:]))
    }

    static func attach(
        _ name: String, _ view: some View, margin: CGFloat = 24, background: Color = Color(nsColor: .windowBackgroundColor)
    ) throws {
        for dark in [false, true] {
            let image = try png(view, dark: dark, margin: margin, background: background)
            Attachment.record(image, named: "\(name)-\(dark ? "dark" : "light").png")
        }
    }

    /// An app with a long name, for the widest message.
    private static let code = PasteTarget(name: "Visual Studio Code – Insiders", bundleIdentifier: "com.microsoft.VSCodeInsiders")

    private static func state(_ outcome: InsertionOutcome, loss: ClipboardLoss? = nil) -> PanelModel.State {
        PanelReport(result: DictationResult(text: "Hello", outcome: outcome, hitDeadline: false, failure: nil),
                    canPaste: true, clipboardLoss: loss).state
    }

    @Test func panel() throws {
        let text = TranscriptSnapshot(runs: [
            .init(text: "Let's move the review to Thursday,", style: .confirmed),
            .init(text: "and send the notes to", style: .tentative),
        ])
        let long = TranscriptSnapshot(runs: [
            .init(text: String(repeating: "We should look at the numbers again before the meeting. ", count: 8),
                  style: .confirmed),
            .init(text: "and then decide", style: .tentative),
        ])
        let hint = "Release to paste"
        let states: [(String, PanelModel.State, TranscriptSnapshot, String)] = [
            ("1-starting", .listening, .empty, hint), ("2-speaking", .listening, text, hint),
            ("3-finishing", .finishing, text, hint), ("4-pasted", .pasted, text, hint),
            ("5-nothing", .nothingHeard, .empty, hint),
            ("6-copied", .kept("Copied. Press ⌘V to paste."), text, hint),
            ("7-problem", .notice("The microphone was disconnected, so dictation stopped."), .empty, hint),
            ("8-long", .listening, long, "⌃⌥Space to finish"),
            ("9-password", .kept("Not pasted: a password field is active. The end may be missing."), long, hint),
            ("10-app-not-allowed", Self.state(.appNotAllowed(Self.code)), text, hint),
            ("11-not-taken", Self.state(.notTaken(nil)), text, hint),
            ("12-not-taken-app", Self.state(.notTaken(Self.code)), long, hint),
            ("13-clipboard-lost", Self.state(.pasted, loss: .init(reason: .tooSlow, isPartial: false)), text, hint),
        ]
        for (name, state, snapshot, stopHint) in states {
            let content = try #require(PanelContent(
                state: state, hasText: !snapshot.isEmpty, stopHint: stopHint, accuracyNote: "Basic accuracy",
                asksMacOS: name.hasSuffix("app") || name.hasSuffix("allowed")))
            try Self.attach("panel-\(name)", PanelBody(content: content, snapshot: snapshot, level: { 0.7 }))
        }
    }

    /// The panel's pictures in the README and the user guide (docs/assets/README.md): once Parakeet
    /// has loaded, so without a note, and on nothing, so they fit a light and a dark page.
    @Test func documentationPanel() throws {
        let text = TranscriptSnapshot(runs: [
            .init(text: "Let's move the review to Thursday,", style: .confirmed),
            .init(text: "and send the notes to", style: .tentative),
        ])
        let states: [(String, PanelModel.State, TranscriptSnapshot)] = [
            ("listening", .listening, .empty), ("speaking", .listening, text), ("pasted", .pasted, text),
        ]
        for (name, state, snapshot) in states {
            let content = try #require(PanelContent(
                state: state, hasText: !snapshot.isEmpty, stopHint: "Release to paste", accuracyNote: nil))
            let panel = PanelBody(content: content, snapshot: snapshot, level: { 0.7 })
            try Self.attach("panel-\(name)", panel, margin: 4, background: .clear)
        }
    }

    private static func setup(_ name: String, _ world: SetupWorld, openedPasteSettings: Bool = false) throws {
        if openedPasteSettings { world.model.setup.openPasteSettings() }
        let view = SetupView(model: world.model)
        // Draws the buttons as in the front window, so the prominent one shows.
        try attach("setup-\(name)", view.environment(\.controlActiveState, .key))
    }

    /// A shortcut nobody uses, held here so that a model can't register it.
    private static func takenHotkey() throws -> (center: HotkeyCenter, shortcut: HotkeyCenter.Shortcut) {
        let shortcut = HotkeyCenter.Shortcut(
            keyCode: UInt32(kVK_F17), modifiers: UInt32(cmdKey | controlKey | optionKey))
        let center = HotkeyCenter()
        try center.register(shortcut)
        return (center, shortcut)
    }

    /// Every step of guided setup, and each way it can look.
    @Test func setup() async throws {
        var worlds: [SetupWorld] = []
        defer { worlds.forEach { $0.cleanUp() } }
        /// A world whose speech model has been checked.
        func world(
            microphone: Permissions.Microphone = .granted, paste: Bool = true, speech: AssetInventory.Status = .installed,
            installed: Bool = true, hotkeyConflict: Bool = false, hearsText: Bool = false, onlyChosenApps: Bool = false,
            hasAppChoice: Bool = false
        ) async -> SetupWorld {
            let world = SetupWorld(microphone: microphone, paste: paste, speech: speech, installed: installed,
                                   hotkeyConflict: hotkeyConflict, hearsText: hearsText, onlyChosenApps: onlyChosenApps,
                                   hasAppChoice: hasAppChoice)
            worlds.append(world)
            await world.engines.prepareSpeechModel()
            world.model.setup.update()
            return world
        }

        try Self.setup("1-microphone", await world(microphone: .notDetermined, paste: false))
        try Self.setup("1-microphone-denied", await world(microphone: .denied, paste: false))

        let speech = await world(paste: false, speech: .supported)
        try Self.setup("2-model-needed", speech)
        var download = Task { await speech.engines.downloadSpeechModel() }
        while speech.engines.speechModel != .downloading { try await Task.sleep(for: .milliseconds(5)) }
        speech.model.setup.update()
        try Self.setup("2-model-downloading", speech)
        // The download asks for the continuation a moment after the state changes.
        try await Task.sleep(for: .milliseconds(50))
        speech.speech.failDownload()
        await download.value
        speech.model.setup.update()
        try Self.setup("2-model-failed", speech)
        let checking = await world(paste: false, speech: .supported)
        checking.speech.holdStatus()
        let recheck = Task { await checking.engines.prepareSpeechModel() }
        while checking.engines.speechModel != .checking { try await Task.sleep(for: .milliseconds(5)) }
        try Self.setup("2-model-checking", checking)
        checking.speech.setStatus(.installed)
        checking.speech.release()
        checking.speech.holdPrepare()
        while checking.engines.speechModel != .preparing { try await Task.sleep(for: .milliseconds(5)) }
        try Self.setup("2-model-loading", checking)
        checking.speech.release()
        await recheck.value
        try Self.setup("2-model-unsupported", await world(paste: false, speech: .unsupported))

        try Self.setup("3-paste", await world(paste: false))
        try Self.setup("3-paste-opened", await world(paste: false), openedPasteSettings: true)
        let restarted = await world(paste: false)
        restarted.model.setup.show(resuming: .paste)
        try Self.setup("3-paste-still-off", restarted)
        try Self.setup("3-paste-still-off-opened", restarted, openedPasteSettings: true)
        // The most this step can hold: still off, and the next restart failed too.
        restarted.model.setup.relaunch()
        while !restarted.model.setup.restartFailed { try await Task.sleep(for: .milliseconds(5)) }
        try Self.setup("3-paste-restart-failed", restarted, openedPasteSettings: true)
        let waiting = await world(paste: false, hearsText: true)
        waiting.model.setup.show(resuming: .paste)
        try await waiting.leaveUnpastedText()
        try Self.setup("3-paste-unpasted-text", waiting, openedPasteSettings: true)

        // macOS 27.3, up to the most this step can hold there too.
        try Self.setup("3-paste-27.3", await world(paste: false, hasAppChoice: true))
        let refusedToRestart = await world(paste: false, hasAppChoice: true)
        refusedToRestart.model.setup.show(resuming: .paste)
        refusedToRestart.model.setup.relaunch()
        while !refusedToRestart.model.setup.restartFailed { try await Task.sleep(for: .milliseconds(5)) }
        try Self.setup("3-paste-27.3-restart-failed", refusedToRestart, openedPasteSettings: true)
        let chosen = await world(onlyChosenApps: true, hasAppChoice: true)
        try Self.setup("3-paste-27.3-chosen-apps", chosen)
        chosen.model.setup.skipPaste()
        try Self.setup("4-try-chosen-apps", chosen)

        let ready = await world()
        await ready.engines.prepareRefinement() // fails: no models here, so no "still loading" note
        try Self.setup("4-try", ready)
        try Self.setup("4-try-loading-accuracy", await world())
        let copies = await world(paste: false, installed: false)
        copies.model.setup.skipPaste()
        try Self.setup("4-try-no-paste-not-installed", copies)
        // The most this step can hold: a long hotkey warning and approval needed.
        let busy = await world(paste: false, hotkeyConflict: true)
        busy.model.hotkey.inputSourceChanged()
        busy.model.setup.skipPaste()
        busy.loginService.status = .requiresApproval
        busy.model.loginItem.refresh()
        busy.model.hotkey.mode = .toggle
        try Self.setup("4-try-busy", busy)
        let refused = await world(hotkeyConflict: true)
        refused.model.hotkey.inputSourceChanged()
        refused.loginService.fails = true
        refused.model.loginItem.set(true)
        try Self.setup("4-try-login-error", refused)
        let taken = try Self.takenHotkey()
        defer { taken.center.invalidate() }
        // With approval needed too: the most this step can hold with a hotkey error.
        let failed = await world(paste: false)
        failed.model.hotkey.changeShortcut(taken.shortcut)
        failed.model.hotkey.activate()
        defer { failed.model.hotkey.deactivate() }
        #expect(failed.model.hotkey.error != nil)
        failed.model.setup.skipPaste()
        failed.loginService.status = .requiresApproval
        failed.model.loginItem.refresh()
        try Self.setup("4-try-hotkey-error", failed)
    }

    private static func settings(
        _ name: String, _ world: SetupWorld, _ tab: AppModel.SettingsTab, showsAdvanced: Bool = false
    ) throws {
        world.model.settingsTab = tab
        let view = SettingsView(model: world.model, showsAdvanced: showsAdvanced)
        for dark in [false, true] {
            for (suffix, data) in try windowPNGs(view.environment(\.controlActiveState, .key), dark: dark) {
                Attachment.record(data, named: "settings-\(name)\(suffix)-\(dark ? "dark" : "light").png")
            }
        }
    }

    /// Draws `view` as a window's content, far off every screen: tab bars, forms and scroll views
    /// only draw fully in a window that is shown. A second image, "-end", shows the bottom of a
    /// view that scrolls.
    private static func windowPNGs(_ view: some View, dark: Bool) throws -> [(String, Data)] {
        let controller = NSHostingController(rootView: view)
        let window = NSWindow(contentViewController: controller)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let size = controller.view.fittingSize
        #expect(size == NSSize(width: 540, height: 460)) // the Settings window's fixed size
        window.setContentSize(size)
        window.setFrameOrigin(NSPoint(x: -20000, y: -20000))
        window.orderFrontRegardless()
        defer { window.close() }
        let content = try #require(window.contentView)

        func snapshot() throws -> Data {
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.3))
            let frame = try #require(content.superview) // with the title bar
            let image = try #require(frame.bitmapImageRepForCachingDisplay(in: frame.bounds))
            frame.cacheDisplay(in: frame.bounds, to: image)
            return try #require(image.representation(using: .png, properties: [:]))
        }
        var images = [("", try snapshot())]

        func scrollViews(in view: NSView) -> [NSScrollView] {
            ((view as? NSScrollView).map { [$0] } ?? []) + view.subviews.flatMap(scrollViews)
        }
        var scrolled = false
        for scroll in scrollViews(in: content) where !scroll.isHiddenOrHasHiddenAncestor {
            guard let document = scroll.documentView else { continue }
            let overflow = document.frame.height - scroll.contentView.bounds.height + scroll.contentInsets.bottom
            guard overflow > 1 else { continue }
            document.scroll(NSPoint(x: 0, y: document.isFlipped ? overflow : 0))
            scrolled = true
        }
        if scrolled { images.append(("-end", try snapshot())) }
        return images
    }

    /// Every Settings tab, and each way it can look.
    @Test func settings() async throws {
        var worlds: [SetupWorld] = []
        defer { worlds.forEach { $0.cleanUp() } }
        func world(
            microphone: Permissions.Microphone = .granted, paste: Bool = true, installed: Bool = true,
            hotkeyConflict: Bool = false, onlyChosenApps: Bool = false
        ) async -> SetupWorld {
            let world = SetupWorld(microphone: microphone, paste: paste, installed: installed,
                                   hotkeyConflict: hotkeyConflict, onlyChosenApps: onlyChosenApps,
                                   hasAppChoice: onlyChosenApps)
            worlds.append(world)
            await world.engines.prepareSpeechModel()
            return world
        }

        let fine = await world()
        try Self.settings("general", fine, .general)
        try Self.settings("general-permissions-off", await world(microphone: .denied, paste: false), .general)
        try Self.settings("general-chosen-apps", await world(onlyChosenApps: true), .general)
        let conflict = await world(hotkeyConflict: true)
        conflict.model.hotkey.inputSourceChanged()
        try Self.settings("general-hotkey-conflict", conflict, .general)
        let accent = await world()
        #expect(accent.model.hotkey.changeShortcut(.init(keyCode: UInt32(kVK_ANSI_E), modifiers: UInt32(optionKey))))
        try Self.settings("general-hotkey-takes-character", accent, .general)
        let taken = try Self.takenHotkey()
        defer { taken.center.invalidate() }
        let failed = await world()
        failed.model.hotkey.changeShortcut(taken.shortcut)
        failed.model.hotkey.activate()
        defer { failed.model.hotkey.deactivate() }
        try Self.settings("general-hotkey-error", failed, .general)
        try Self.settings("general-not-installed", await world(installed: false), .general)
        let approval = await world()
        approval.loginService.status = .requiresApproval
        approval.model.loginItem.refresh()
        try Self.settings("general-login-approval", approval, .general)

        try Self.settings("dictation", fine, .dictation)
        try Self.settings("dictation-advanced", fine, .dictation, showsAdvanced: true)
        // A real import of the small voice-activity model, then one that is refused.
        let imported = await world()
        await imported.model.models.importModel(from: ModelLocation.root.appending(path: "Models/silero-vad"))
        #expect(imported.model.models.message?.isError == false)
        try Self.settings("dictation-imported", imported, .dictation, showsAdvanced: true)
        let empty = FileManager.default.temporaryDirectory.appending(path: "zclack-not-a-model-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: empty) }
        await imported.model.models.importModel(from: empty)
        #expect(imported.model.models.message?.isError == true)
        try Self.settings("dictation-import-failed", imported, .dictation, showsAdvanced: true)
        // At the next launch a file of the imported copy has changed.
        let file = try #require(FileManager.default.enumerator(at: imported.modelStore, includingPropertiesForKeys: nil)?
            .compactMap { $0 as? URL }.first { $0.path.contains("Models/silero-vad/") && $0.pathExtension == "json" })
        try Data("changed".utf8).write(to: file)
        let relaunched = SetupWorld(relaunching: imported)
        worlds.append(relaunched)
        await relaunched.model.models.checkChangedCopies()
        #expect(relaunched.model.models.refusedChoiceNotice != nil)
        try Self.settings("dictation-model-refused", relaunched, .dictation)

        try Self.settings("privacy-history-off", fine, .privacy)
        let saving = await world()
        saving.model.history.setEnabled(true)
        saving.model.history.setSavesAudio(true)
        try Self.settings("privacy-history-on", saving, .privacy)
        let drafting = await world()
        drafting.model.draft.setEnabled(true)
        try Self.settings("privacy-draft-on", drafting, .privacy)

        try Self.settings("about", fine, .about)
    }
}
