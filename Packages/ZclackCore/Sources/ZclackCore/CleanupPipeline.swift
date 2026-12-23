import Foundation
import Synchronization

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

/// Rules, then the model within `budget(for:)`, then the guard; falls back to the rules output
/// (spec §3.3, §4.3; ADR-010). Never throws and never takes much longer than `budget(for:)`.
public struct CleanupPipeline: Sendable {
    public var rules: Bool
    public var model: (any TextCleaner)?
    /// The model's time budget for text of up to `budgetWordAllowance` words.
    public var budget: Duration
    /// Extra budget for each word beyond `budgetWordAllowance`.
    public var perWordBudget: Duration
    /// The most the budget grows to with length (a larger `budget` is never cut down).
    public var maxBudget: Duration
    public var maxChangeRatio: Double

    /// Words covered by the base `budget`.
    public static let budgetWordAllowance = 40

    public init(
        rules: Bool = true,
        model: (any TextCleaner)? = nil,
        budget: Duration = .milliseconds(800),
        perWordBudget: Duration = .milliseconds(10),
        maxBudget: Duration = .seconds(2),
        maxChangeRatio: Double = 0.35
    ) {
        self.rules = rules
        self.model = model
        self.budget = budget
        self.perWordBudget = perWordBudget
        self.maxBudget = maxBudget
        self.maxChangeRatio = maxChangeRatio
    }

    public var isActive: Bool { rules || model != nil }

    /// The model's time budget for `text`: `budget` plus `perWordBudget` for each word beyond
    /// `budgetWordAllowance`, at most `maxBudget` (800 ms + 10 ms per word beyond 40, at most
    /// 2 s, by default). Longer text takes the model longer, and per-segment cleanup runs in the
    /// background while the user talks; at stop the session waits a fixed, shorter deadline.
    public func budget(for text: String) -> Duration {
        let extraWords = max(0, text.split(whereSeparator: \.isWhitespace).count - Self.budgetWordAllowance)
        return max(budget, min(maxBudget, budget + perWordBudget * extraWords))
    }

    /// Step 1, instant: the rules alone (or the text unchanged when rules are off).
    public func rulesOnly(_ text: String, context: CleanupContext) -> CleanupOutcome {
        guard rules else { return CleanupOutcome(text: text, source: .none, rejection: nil) }
        let cleaned = RuleCleaner.droppingRestarts(
            in: RuleCleaner.clean(text, continuing: context.continuesSentence), continuing: context.continuesSentence,
            afterQuestion: RuleCleaner.endsWithQuestion(context.previousText))
        return CleanupOutcome(text: RepeatedWords.dropping(in: cleaned), source: .rules, rejection: nil)
    }

    /// Step 2: the model within `budget(for: base)`, on `base` (the output of `rulesOnly`). Returns `base`
    /// unchanged unless the model's output passes the guard.
    ///
    /// The model gets the whole of `base`, line breaks included. Breaks are user commands, so its
    /// output must keep them: line breaks it drops at the very start or end are put back, and an
    /// output whose breaks differ anywhere else is rejected by the guard (falling back to `base`).
    /// Simpler than cleaning each line on its own, and one call fits the budget better.
    ///
    /// Cancelling the caller cancels the model call and returns `base` at once.
    public func refine(_ base: String, context: CleanupContext) async -> CleanupOutcome {
        let fallbackSource: CleanupOutcome.Source = rules ? .rules : .none
        guard let model, !base.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return CleanupOutcome(text: base, source: fallbackSource, rejection: nil)
        }
        switch await Self.run(within: budget(for: base), { try await model.clean(base, context: context) }) {
        case .timedOut:
            return CleanupOutcome(text: base, source: fallbackSource, rejection: "timed out")
        case .failed(let message):
            return CleanupOutcome(text: base, source: fallbackSource, rejection: message)
        case .text(let output):
            var candidate = Self.fitted(output, to: base, continuing: context.continuesSentence)
            if rules { candidate = RuleCleaner.clean(candidate, continuing: context.continuesSentence) }
            switch CleanupGuard.verdict(original: base, candidate: candidate, maxChangeRatio: maxChangeRatio) {
            case .accepted:
                return CleanupOutcome(text: candidate, source: .model, rejection: nil)
            case .rejected(let reason):
                return CleanupOutcome(text: base, source: fallbackSource, rejection: reason)
            }
        }
    }

    /// Rules, then the model. Same as `refine(rulesOnly(text).text)`.
    public func clean(_ text: String, context: CleanupContext) async -> CleanupOutcome {
        await refine(rulesOnly(text, context: context).text, context: context)
    }

    /// Undoes model edits that break how `base` joins its neighbours: `base`'s leading and
    /// trailing line breaks are restored; text continuing a sentence keeps its lowercase first
    /// word; and text that stops mid-sentence (no ".", "!" or "?" at the end) gets no added
    /// terminal punctuation, so the next segment still continues it. A trailing ",", ";" or ":"
    /// the model replaced with terminal punctuation is put back.
    static func fitted(_ output: String, to base: String, continuing: Bool) -> String {
        var body = output.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedBase = base.trimmingCharacters(in: .whitespacesAndNewlines)
        if continuing, let baseFirst = trimmedBase.first, baseFirst.isLowercase, let first = body.first,
           first.isUppercase, firstWord(body).lowercased() == firstWord(trimmedBase).lowercased()
        {
            body = first.lowercased() + body.dropFirst()
        }
        if let baseLast = trimmedBase.last, !".!?".contains(baseLast) {
            var replaced = false
            while let last = body.last, ".!?".contains(last), !body.hasSuffix("...") {
                body.removeLast()
                replaced = true
            }
            if replaced, ",;:".contains(baseLast), let last = body.last, !",;:".contains(last) {
                body.append(baseLast)
            }
        }
        let leading = base.prefix { $0.isNewline }
        let trailing = String(base.reversed().prefix { $0.isNewline })
        return leading + body + trailing
    }

    private static func firstWord(_ text: String) -> Substring {
        text.prefix { $0.isLetter || $0.isNumber || $0 == "'" || $0 == "’" }
    }

    enum ModelResult: Sendable, Equatable {
        case text(String)
        case failed(String)
        case timedOut
    }

    /// Runs `work`, giving up after `budget` (and cancelling it). Cancelling the caller cancels
    /// `work` and returns `.failed("cancelled")` at once, even if `work` ignores cancellation.
    static func run(within budget: Duration, _ work: @escaping @Sendable () async throws -> String) async -> ModelResult {
        if Task.isCancelled { return .failed("cancelled") }
        let race = Race()
        let model = Task {
            do { race.settle(.text(try await work())) } catch { race.settle(.failed(String(describing: error))) }
        }
        let timer = Task {
            try await Task.sleep(for: budget)
            race.settle(.timedOut)
        }
        let result = await withTaskCancellationHandler {
            await race.result()
        } onCancel: {
            race.settle(.failed("cancelled"))
        }
        // Whoever won, the others are done: stop the model (timeout, cancel) and the timer.
        model.cancel()
        timer.cancel()
        return result
    }
}

/// The first `settle` wins and resumes the waiter (whether it starts waiting before or after).
private final class Race: Sendable {
    private let once = Once()
    private let state = Mutex<(result: CleanupPipeline.ModelResult?, waiter: CheckedContinuation<CleanupPipeline.ModelResult, Never>?)>((nil, nil))

    func settle(_ result: CleanupPipeline.ModelResult) {
        guard once.claim() else { return }
        let waiter = state.withLock { state in
            state.result = result
            defer { state.waiter = nil }
            return state.waiter
        }
        waiter?.resume(returning: result)
    }

    func result() async -> CleanupPipeline.ModelResult {
        await withCheckedContinuation { continuation in
            let ready = state.withLock { state in
                if state.result == nil { state.waiter = continuation }
                return state.result
            }
            if let ready { continuation.resume(returning: ready) }
        }
    }
}
