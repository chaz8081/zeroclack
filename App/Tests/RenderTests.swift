import AppKit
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
}
