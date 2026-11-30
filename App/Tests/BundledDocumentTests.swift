import Testing
@testable import Zclack

@Test func licensesAreBundledAndCreditParakeet() throws {
    let text = try BundledDocument.licenses.load()
    #expect(text.contains("Parakeet TDT 0.6B v3"))
    #expect(text.contains("CC BY 4.0"))
}

@Test func privacyPolicyIsBundled() throws {
    let text = try BundledDocument.privacy.load()
    #expect(text.hasPrefix("# Privacy"))
}

@Test func missingDocumentThrows() {
    #expect(throws: BundledDocument.Missing.self) {
        try BundledDocument(name: "DOES_NOT_EXIST").load()
    }
}
