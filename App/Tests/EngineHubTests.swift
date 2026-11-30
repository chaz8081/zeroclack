import Foundation
import Testing
@testable import Zclack

@MainActor
@Suite struct EngineHubTests {
    @Test func noRecognizerUntilTheSpeechModelIsReady() {
        let hub = EngineHub(modelRoot: FileManager.default.temporaryDirectory)
        #expect(hub.speechModel == .unknown)
        #expect(!hub.canDictate)
        #expect(hub.makeRecognizer() == nil)
    }

    @Test func missingParakeetMakesRefinementUnavailable() async {
        let hub = EngineHub(modelRoot: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
        await hub.prepareRefinement()
        guard case .unavailable = hub.refinement else {
            Issue.record("expected unavailable, got \(hub.refinement)")
            return
        }
    }
}
