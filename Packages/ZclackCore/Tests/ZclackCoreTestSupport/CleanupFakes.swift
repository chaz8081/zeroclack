import Synchronization
import ZclackCore

// Fakes for the cleanup pipeline, used by ZclackCoreTests and ZclackCoreTimingTests.

package struct FakeModel: TextCleaner {
    package let respond: @Sendable (String, CleanupContext) async throws -> String

    package init(respond: @escaping @Sendable (String, CleanupContext) async throws -> String) {
        self.respond = respond
    }
    package func clean(_ text: String, context: CleanupContext) async throws -> String {
        try await respond(text, context)
    }
}

package final class Flag: Sendable {
    private let value = Mutex(false)

    package init() {}
    package func set() { value.withLock { $0 = true } }
    package var isSet: Bool { value.withLock { $0 } }
}

/// A sentence of `count` different words.
package func numberedWords(_ count: Int) -> String {
    (0..<count).map { "word\($0)" }.joined(separator: " ") + "."
}
