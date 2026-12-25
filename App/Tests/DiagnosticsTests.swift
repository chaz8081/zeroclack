import AppKit
import SwiftUI
import Testing
import ZclackCore
@testable import Zclack

@MainActor
@Suite struct DiagnosticsTests {
    @Test func reportsStatesByNameAndNeverTheirSentences() {
        let log = ErrorLog(now: { Date(timeIntervalSince1970: 0) }, write: { _ in })
        log.record(NSError(domain: NSPOSIXErrorDomain, code: 2), at: .history)
        let text = DiagnosticsReport.text(.sample(events: log.entries), timeZone: .gmt)
        for line in [
            "zclack 0.2.0 (7)", "macOS 27.2.0 (26B1)", "Mac: Mac16,1, Apple M4, 16 GB", "  Microphone: granted",
            "  Paste: no", "  Apple speech model: failed", "  Parakeet refinement: unavailable",
            "  Apple Intelligence: unavailable", "  Parakeet copy: imported", "  Silero copy: none",
            "  Hotkey mode: holdToTalk", "  Hotkey registered: yes", "  Recognition: Apple and Parakeet",
            "  1970-01-01 00:00:00  error at history: NSError, domain NSPOSIXErrorDomain, code 2",
        ] {
            #expect(text.contains(line + "\n"), "\(line)")
        }
        #expect(!text.contains("alex") && !text.contains("Alex") && !text.contains("Zebras"))
    }

    @Test func saysWhenThereAreNoEvents() {
        #expect(DiagnosticsReport.text(.sample()).hasSuffix("Recent events\n  none\n"))
    }

    @Test func readsThisMac() {
        let machine = DiagnosticsReport.Machine.current()
        #expect(machine.model != "?" && machine.chip != "?" && machine.macOSBuild != "?")
        #expect(machine.memoryBytes > 0)
    }

    @Test func viewDraws() throws {
        let view = NSHostingView(rootView: DiagnosticsView(report: DiagnosticsReport.text(.sample()), copy: { _ in }))
        view.frame = NSRect(x: 0, y: 0, width: 480, height: 460)
        view.layoutSubtreeIfNeeded()
        let image = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: image)
        #expect(image.pixelsWide >= 480)
    }
}

extension DiagnosticsReport.Values {
    /// A made-up Mac, with words in every state that carries a sentence.
    static func sample(events: [ErrorLog.Entry] = []) -> DiagnosticsReport.Values {
        DiagnosticsReport.Values(
            app: AppVersion(info: ["CFBundleShortVersionString": "0.2.0", "CFBundleVersion": "7"]),
            machine: .init(
                macOSVersion: "27.2.0", macOSBuild: "26B1", model: "Mac16,1", chip: "Apple M4",
                memoryBytes: 16 << 30),
            microphone: .granted, paste: false, speechModel: .failed("Loading failed: /Users/alex/model"),
            refinement: .unavailable("Alex's secret"), aiCleanupAvailability: .unavailable("Zebras"),
            parakeetCopy: .imported, sileroCopy: nil, hotkeyMode: .holdToTalk, hotkeyRegistered: true,
            hotkeyClashes: false, cleanUpText: true, aiCleanup: false, refinesWithParakeet: true, history: false,
            historyAudio: false, joinsDictations: false, events: events)
    }
}
