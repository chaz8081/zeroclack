import Foundation
import Testing
import ZclackCore
@testable import Zclack

@MainActor
@Suite struct AppModelTests {
    private func defaults() -> UserDefaults {
        UserDefaults(suiteName: "dev.zclack.tests.\(UUID().uuidString)")!
    }

    @Test func hotkeyModeDefaultsToHoldToTalkAndPersists() {
        let store = defaults()
        let model = AppModel(defaults: store)
        #expect(model.hotkeyMode == .holdToTalk)
        model.hotkeyMode = .toggle
        #expect(AppModel(defaults: store).hotkeyMode == .toggle)
    }

    @Test func launchWorkIsSkippedWhileHostingTests() {
        #expect(AppModel.isHostingTests)
    }

    @Test func transcriptTextJoinsRunsInOrder() {
        let snapshot = TranscriptSnapshot(runs: [.init(text: "Hello world.", style: .confirmed), .init(text: "how", style: .tentative)])
        #expect(String(TranscriptView.attributed(snapshot).characters) == "Hello world. how")
    }
}
