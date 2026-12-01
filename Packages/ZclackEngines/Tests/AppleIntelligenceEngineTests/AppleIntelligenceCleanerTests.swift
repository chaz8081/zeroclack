import Foundation
import FoundationModels
import Testing
import ZclackCore
@testable import AppleIntelligenceEngine

@Suite struct AppleIntelligenceCleanerTests {
    @Test func availabilityExplainsWhyNot() {
        #expect(AppleIntelligenceCleaner.availability(from: .available) == .available)
        #expect(AppleIntelligenceCleaner.availability(from: .unavailable(.appleIntelligenceNotEnabled))
            == .unavailable("Apple Intelligence is turned off in System Settings."))
        #expect(AppleIntelligenceCleaner.availability(from: .unavailable(.deviceNotEligible))
            == .unavailable("This Mac doesn't support Apple Intelligence."))
        #expect(AppleIntelligenceCleaner.availability(from: .unavailable(.modelNotReady))
            == .unavailable("Apple Intelligence is still getting its model ready."))
    }

    @Test func promptHoldsTheTextAndOptionalContext() {
        let plain = AppleIntelligenceCleaner.prompt(for: "um hello", context: CleanupContext())
        #expect(plain == "Text to clean:\num hello")
        let withContext = AppleIntelligenceCleaner.prompt(for: "left", context: CleanupContext(previousText: "and we"))
        #expect(withContext.hasPrefix("Earlier text, for context only (do not repeat it):\nand we\n\n"))
        #expect(withContext.hasSuffix("Text to clean:\nleft"))
    }

    @Test func tokenLimitScalesWithTheText() {
        #expect(AppleIntelligenceCleaner.tokenLimit(for: "hi") == 64)
        #expect(AppleIntelligenceCleaner.tokenLimit(for: String(repeating: "a", count: 400)) == 232)
    }

    /// Runs only where Apple Intelligence is on. Whatever the model says, the pipeline must keep
    /// numbers, names and negations.
    @Test(.enabled(if: AppleIntelligenceCleaner.availability == .available))
    func cleansARestartWithoutChangingFacts() async {
        let pipeline = CleanupPipeline(rules: true, model: AppleIntelligenceCleaner(), budget: .seconds(10))
        let outcome = await pipeline.clean(
            "I don't, I don't want to move the meeting with Priya to the 15th.", context: CleanupContext())
        for word in ["don't", "Priya", "15th"] {
            #expect(outcome.text.contains(word), "\(word) missing: \(outcome.text) (\(outcome.rejection ?? "accepted"))")
        }
    }
}
