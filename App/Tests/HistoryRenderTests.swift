import SwiftUI
import Testing
@testable import Zclack

extension RenderTests {
    /// The History window and Settings › Privacy with saved entries.
    @Test func history() throws {
        let suite = "dev.zclack.tests.render.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let folder = FileManager.default.temporaryDirectory.appending(path: "zclack-render-\(UUID().uuidString)")
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: folder)
        }
        let store = HistoryStore(defaults: defaults, folder: folder)
        store.setEnabled(true)
        store.setSavesAudio(true)
        let texts = [
            "Let's move the review to Thursday and send the notes to the team.",
            "The minutes of the whole planning meeting.", "Buy milk.",
        ]
        for (index, text) in texts.enumerated() {
            store.setRecordingsExpire(index != 0)
            store.record(
                .init(text: text, outcome: .pasted, duration: index == 1 ? 900 : 4, refined: true, aiCleanup: false,
                      audioCut: index == 1),
                audio: [0.1])
        }
        try Self.attach("history-window", HistoryView(history: store).frame(width: 560, height: 460), margin: 0)
        try Self.attach("history-settings", PrivacySettings(history: store, draft: DraftStore(defaults: defaults, folder: folder.appending(path: "Draft")))
            .frame(width: 480, height: 520), margin: 0)
    }
}
