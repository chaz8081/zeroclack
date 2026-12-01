import Foundation

/// Text that came before the text being cleaned (the previous segments, already cleaned).
public struct CleanupContext: Sendable, Equatable {
    public var previousText: String

    public init(previousText: String = "") {
        self.previousText = previousText
    }

    /// The previous text stops mid-sentence, so the next text continues that sentence.
    public var continuesSentence: Bool {
        guard let last = previousText.trimmingCharacters(in: CharacterSet(charactersIn: " \t")).last else { return false }
        return !".!?\n".contains(last)
    }
}

/// Pass 3 model step (spec §3.2): cleaned text for `text`. May be slow or throw; the pipeline
/// enforces the budget and checks the result.
public protocol TextCleaner: Sendable {
    func clean(_ text: String, context: CleanupContext) async throws -> String
}

public struct CleanupOutcome: Sendable, Equatable {
    public enum Source: Sendable, Equatable {
        /// Nothing enabled: the text is unchanged.
        case none
        /// Rules only (the model was off, slow, failed or rejected).
        case rules
        /// The model's output passed the guard.
        case model
    }

    public var text: String
    public var source: Source
    /// Why the model's output was not used, if the model ran.
    public var rejection: String?

    public init(text: String, source: Source, rejection: String?) {
        self.text = text
        self.source = source
        self.rejection = rejection
    }
}

/// Rules, then the model within `budget`, then the guard; falls back to the rules output
/// (spec §3.3, §4.3; ADR-010). Never throws and never takes much longer than `budget`.
public struct CleanupPipeline: Sendable {
    public var rules: Bool
    public var model: (any TextCleaner)?
    public var budget: Duration
    public var maxChangeRatio: Double

    public init(
        rules: Bool = true,
        model: (any TextCleaner)? = nil,
        budget: Duration = .milliseconds(800),
        maxChangeRatio: Double = 0.35
    ) {
        self.rules = rules
        self.model = model
        self.budget = budget
        self.maxChangeRatio = maxChangeRatio
    }

    public var isActive: Bool { rules || model != nil }

    public func clean(_ text: String, context: CleanupContext) async -> CleanupOutcome {
        let continuing = context.continuesSentence
        let base = rules ? RuleCleaner.clean(text, continuing: continuing) : text
        let fallbackSource: CleanupOutcome.Source = rules ? .rules : .none
        guard let model, !base.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return CleanupOutcome(text: base, source: fallbackSource, rejection: nil)
        }
        switch await Self.run(within: budget, { try await model.clean(base, context: context) }) {
        case .timedOut:
            return CleanupOutcome(text: base, source: fallbackSource, rejection: "timed out")
        case .failed(let message):
            return CleanupOutcome(text: base, source: fallbackSource, rejection: message)
        case .text(let candidate):
            switch CleanupGuard.verdict(original: base, candidate: candidate, maxChangeRatio: maxChangeRatio) {
            case .accepted:
                let cleaned = rules ? RuleCleaner.clean(candidate, continuing: continuing) : candidate
                return CleanupOutcome(text: cleaned, source: .model, rejection: nil)
            case .rejected(let reason):
                return CleanupOutcome(text: base, source: fallbackSource, rejection: reason)
            }
        }
    }

    enum ModelResult: Sendable {
        case text(String)
        case failed(String)
        case timedOut
    }

    /// Runs `work`, giving up after `budget` (and cancelling it).
    static func run(within budget: Duration, _ work: @escaping @Sendable () async throws -> String) async -> ModelResult {
        let once = Once()
        let task = Task { try await work() }
        return await withCheckedContinuation { continuation in
            Task {
                let result: ModelResult
                do { result = .text(try await task.value) } catch { result = .failed(String(describing: error)) }
                if once.claim() { continuation.resume(returning: result) }
            }
            Task {
                try? await Task.sleep(for: budget)
                if once.claim() {
                    task.cancel()
                    continuation.resume(returning: .timedOut)
                }
            }
        }
    }
}
