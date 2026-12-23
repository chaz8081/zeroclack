import AppKit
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
    static func png(_ view: some View, dark: Bool) throws -> Data {
        let host = NSHostingView(rootView: view.padding(24).background(Color(nsColor: .windowBackgroundColor)))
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

    static func attach(_ name: String, _ view: some View) throws {
        for dark in [false, true] {
            Attachment.record(try png(view, dark: dark), named: "\(name)-\(dark ? "dark" : "light").png")
        }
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
        let states: [(String, AppModel.PanelState, TranscriptSnapshot, String)] = [
            ("1-starting", .listening, .empty, hint), ("2-speaking", .listening, text, hint),
            ("3-finishing", .finishing, text, hint), ("4-pasted", .pasted, text, hint),
            ("5-nothing", .nothingHeard, .empty, hint),
            ("6-copied", .kept("Copied. Press ⌘V to paste."), text, hint),
            ("7-problem", .notice("The microphone was disconnected, so dictation stopped."), .empty, hint),
            ("8-long", .listening, long, "⌃⌥Space to finish"),
            ("9-password", .kept("Not pasted: a password field is active. The end may be missing."), long, hint),
        ]
        for (name, state, snapshot, stopHint) in states {
            let content = try #require(PanelContent(
                state: state, hasText: !snapshot.isEmpty, stopHint: stopHint, accuracyNote: "Basic accuracy"))
            try Self.attach("panel-\(name)", PanelBody(content: content, snapshot: snapshot, level: { 0.7 }))
        }
    }

    private static func setup(_ name: String, _ world: SetupWorld, openedPasteSettings: Bool = false) throws {
        let view = SetupView(model: world.model, openedPasteSettings: openedPasteSettings)
        // Draws the buttons as in the front window, so the prominent one shows.
        try attach("setup-\(name)", view.environment(\.controlActiveState, .key))
    }

    /// Every step of guided setup, and each way it can look.
    @Test func setup() async throws {
        var worlds: [SetupWorld] = []
        defer { worlds.forEach { $0.cleanUp() } }
        /// A world whose speech model has been checked.
        func world(
            microphone: Permissions.Microphone = .granted, paste: Bool = true, speech: AssetInventory.Status = .installed,
            installed: Bool = true, hotkeyConflict: Bool = false
        ) async -> SetupWorld {
            let world = SetupWorld(microphone: microphone, paste: paste, speech: speech, installed: installed,
                                   hotkeyConflict: hotkeyConflict)
            worlds.append(world)
            await world.engines.prepareSpeechModel()
            world.model.updateSetup()
            return world
        }

        try Self.setup("1-microphone", await world(microphone: .notDetermined, paste: false))
        try Self.setup("1-microphone-denied", await world(microphone: .denied, paste: false))

        let speech = await world(paste: false, speech: .supported)
        try Self.setup("2-model-needed", speech)
        var download = Task { await speech.engines.downloadSpeechModel() }
        while speech.engines.speechModel != .downloading { try await Task.sleep(for: .milliseconds(5)) }
        speech.model.updateSetup()
        try Self.setup("2-model-downloading", speech)
        // The download asks for the continuation a moment after the state changes.
        try await Task.sleep(for: .milliseconds(50))
        speech.speech.failDownload()
        await download.value
        speech.model.updateSetup()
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
        restarted.model.showSetup(resuming: .paste)
        try Self.setup("3-paste-still-off", restarted)
        try Self.setup("3-paste-still-off-opened", restarted, openedPasteSettings: true)

        let ready = await world()
        await ready.engines.prepareRefinement() // fails: no models here, so no "still loading" note
        try Self.setup("4-try", ready)
        try Self.setup("4-try-loading-accuracy", await world())
        let copies = await world(paste: false, installed: false)
        copies.model.skipPasteSetup()
        try Self.setup("4-try-no-paste-not-installed", copies)
        // The most this step can hold: a long hotkey warning and approval needed.
        let busy = await world(paste: false, hotkeyConflict: true)
        busy.model.inputSourceChanged()
        busy.model.skipPasteSetup()
        busy.loginService.status = .requiresApproval
        busy.model.loginItem.refresh()
        busy.model.hotkeyMode = .toggle
        try Self.setup("4-try-busy", busy)
        let refused = await world(hotkeyConflict: true)
        refused.model.inputSourceChanged()
        refused.loginService.fails = true
        refused.model.loginItem.set(true)
        try Self.setup("4-try-login-error", refused)
    }
}
