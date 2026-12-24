# zclack Dictation (Core Slice) Implementation Plan

> **Record, not instructions.** Plan of 2026-11-30, carried out as [ADR-009](../../../DECISIONS.md#adr-009-dictation-core-slice). For zclack as it is now, read [the architecture](../../architecture.md).

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Hold ⌃⌥Space, speak, see live text in a floating panel that is refined in place by Parakeet, release, and have the final text pasted into the app you were typing in, fully offline.

**Architecture:** Pure logic lives in `ZclackCore` and is built test-first. It covers word timing, the pass-1/pass-2 transcript merge, segment force-cut, the app's `DictationPipeline`, the hotkey gesture, and the `DictationSession` state machine with its 1.5 s stop deadline. The engine adapters gain word-timed Apple results. The app layer is AppKit/SwiftUI glue: a Carbon hotkey, a paste inserter, the engine hub (warm-up and fallback), a non-activating panel, and a first-run setup window. The Parakeet and Silero models are staged into the app bundle at build time from a local folder, checked against a committed SHA-256 manifest, and verified again by the privacy check.

**Tech Stack:** Swift 6 (strict concurrency), SwiftUI + AppKit, Swift Testing, Apple `SpeechAnalyzer`, FluidAudio 0.18.5 (Parakeet TDT v3 + Silero VAD), Carbon `RegisterEventHotKey`, CoreGraphics `CGEvent`, XcodeGen, bash CI scripts.

**Spec:** `docs/records/specs/2026-11-29-app-design.md` (§3.3, §3.4, §3.6, §4, §5, §5.2). Decisions: ADR-008 and ADR-009 (ADR-009 is written in Task 14).

---

## Scope (owner decisions, 2026-11-30)

- **In:**
  - hotkey with hold-to-talk (default) and press-to-toggle
  - live panel
  - Apple pass 1 + Silero + Parakeet pass 2
  - paste on stop
  - first-run setup: microphone, Accessibility, consent to Apple's speech-model download, model warm-up status
  - bundled Parakeet and Silero
  - Apple-only fallback
  - stable local signing option
  - docs
- **Out (later plans):**
  - pass-3 cleanup (rules and LLM)
  - history
  - model import
  - settings window
  - configurable hotkey
- **Default hotkey:** ⌃⌥Space (Carbon key code `kVK_Space`, modifiers `controlKey | optionKey`).

## Conventions (every task)

- **Toolchain:**
  - Start every shell with `export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`.
  - Run Swift as `xcrun swift …`, never bare `swift`: swiftly's 6.1.2 shadows Xcode and fails on `swift-tools-version: 6.2`.
- **Commands:**

  | What | Command |
  |---|---|
  | Package tests, one suite | `xcrun swift test --package-path Packages/ZclackCore --filter <SuiteName>` |
  | Engine tests (no models) | `xcrun swift test --package-path Packages/ZclackEngines --skip transcribesSmokeFixture` |
  | Regenerate project | `xcodegen generate` (after any `project.yml` or new app file change) |
  | App tests | `xcodebuild -project Zclack.xcodeproj -scheme Zclack -destination 'platform=macOS' -derivedDataPath build/DerivedData test -only-testing:ZclackTests/<SuiteName> 2>&1 \| grep -E "Test run with\|✘\|error:\|\*\* TEST"` |
  | Everything | `Tools/ci/run-all.sh` (needs the staged models from Task 8) |

- **Tests:**
  - New tests go in `@Suite struct <Name>Tests { … }` so `--filter` and `-only-testing` can select them.
  - Core tests use `@testable import ZclackCore`.
- **Hard rules (privacy and licensing):**
  - No network code, no new dependencies, no telemetry.
  - Never call `URLSession`, never add an entitlement, and never add a package.
  - If a step seems to need any of these, stop and report BLOCKED.
- **Commits:**
  - Small, conventional (`feat(core): …`, `test(ci): …`, `docs: …`).
  - Only the files the task names.
  - Never commit `build/`, models, or `Tests/fixtures/dictation/*.wav`.
- **Owner's models:** they live at `~/Library/Application Support/zclack-spike/Models/{parakeet-tdt-0.6b-v3,silero-vad}`. They are already downloaded; do not re-download.

## File map

| File | Responsibility |
|---|---|
| `Packages/ZclackCore/Sources/ZclackCore/TimedTokenizer.swift` | Split recognizer text pieces into timed words |
| `Packages/ZclackCore/Sources/ZclackCore/TranscriptTypes.swift` | `Pass1Result`, `ConfirmedSegment`, `TranscriptEvent`, `TranscriptSnapshot`, `TimeSpan.midpoint` |
| `Packages/ZclackCore/Sources/ZclackCore/TranscriptMerger.swift` | Word-level merge of pass 1 and pass 2 (spec §4.2) |
| `Packages/ZclackCore/Sources/ZclackCore/Segmentation.swift` (modify) | Segment coverage, 20 s force-cut, quietest frame |
| `Packages/ZclackCore/Sources/ZclackCore/DictationPipeline.swift` | App pipeline: timed pass 1, optional refinement, per-segment failure tolerance |
| `Packages/ZclackCore/Sources/ZclackCore/HotkeyGesture.swift` | Hold-to-talk / toggle press-release reducer |
| `Packages/ZclackCore/Sources/ZclackCore/DictationSession.swift` | Session state machine, stop deadline, insertion hand-off |
| `Packages/ZclackCore/Sources/ZclackAudio/MicrophoneSource.swift` (modify) | Conform to `AudioCapture` |
| `Packages/ZclackEngines/Sources/AppleSpeechEngine/AppleStreamingRecognizer.swift` (modify) | Word-timed results (`TimedStreamingRecognizer`) |
| `Tools/models/stage-models.sh`, `Tools/models/models.sha256` | Verified model staging into `build/ModelsStaging/Models` |
| `Tools/ci/check-privacy.sh`, `Tools/ci/test-checks.sh`, `Tools/ci/build-app.sh`, `Tools/ci/run-all.sh` (modify) | Model manifest check, self-tests, staging, signing identity |
| `project.yml` (modify) | Bundle models; test fixture resource |
| `App/Sources/Dictation/PasteInserter.swift` | Clipboard-safe paste insertion |
| `App/Sources/Dictation/HotkeyCenter.swift` | Carbon global hotkey |
| `App/Sources/Dictation/EngineHub.swift` | Engine warm-up, asset consent, recognizer choice, `ModelLocation` |
| `App/Sources/Dictation/Permissions.swift` | Microphone and Accessibility status and requests |
| `App/Sources/Dictation/AppModel.swift` | Wires hotkey → session → panel → inserter |
| `App/Sources/Panel/PanelController.swift`, `App/Sources/Panel/TranscriptView.swift` | Floating non-activating panel |
| `App/Sources/Setup/SetupView.swift` | First-run checklist window |
| `App/Sources/MenuContent.swift`, `App/Sources/ZclackApp.swift` (modify) | Menu items, status, launch wiring |
| `App/Tests/*Tests.swift` | App-hosted tests |
| `PRIVACY.md`, `README.md`, `THIRD_PARTY_LICENSES.md`, `DECISIONS.md`, spec (modify) | Docs, ADR-009 |

---

### Task 1: Timed words from recognizer text pieces

Apple gives an `AttributedString` whose runs carry audio time ranges. Runs do not line up with words: a run may be `" world"`, part of a word, or untimed punctuation. This task turns pieces into whitespace-delimited words, each timed by the union of its characters' pieces, so joining the words with spaces reproduces the recognizer's text.

**Files:**
- Create: `Packages/ZclackCore/Sources/ZclackCore/TimedTokenizer.swift`
- Test: `Packages/ZclackCore/Tests/ZclackCoreTests/TimedTokenizerTests.swift`

- [ ] **Step 1: Write the failing tests**

```swift
import Testing
@testable import ZclackCore

@Suite struct TimedTokenizerTests {
    private func piece(_ text: String, _ start: Double? = nil, _ end: Double? = nil) -> TimedTokenizer.Piece {
        TimedTokenizer.Piece(text: text, span: start.map { TimeSpan(start: $0, end: end!) })
    }
    private let whole = TimeSpan(start: 0, end: 5)

    @Test func leadingSpacesSplitWordsAndPunctuationStaysAttached() {
        let words = TimedTokenizer.words(from: [piece("Hello", 0, 0.5), piece(" world", 0.5, 1.0), piece(".")], fallback: whole)
        #expect(words.map(\.text) == ["Hello", "world."])
        #expect(words[0].span == TimeSpan(start: 0, end: 0.5))
        #expect(words[1].span == TimeSpan(start: 0.5, end: 1.0))
    }

    @Test func wordSplitAcrossPiecesUnionsTheirSpans() {
        let words = TimedTokenizer.words(from: [piece("Hel", 0, 0.2), piece("lo", 0.2, 0.4), piece(" there", 0.5, 0.9)], fallback: whole)
        #expect(words.map(\.text) == ["Hello", "there"])
        #expect(words[0].span == TimeSpan(start: 0, end: 0.4))
    }

    @Test func wordsInOnePieceShareItsSpan() {
        let words = TimedTokenizer.words(from: [piece("good morning", 1, 2)], fallback: whole)
        #expect(words.map(\.span) == [TimeSpan(start: 1, end: 2), TimeSpan(start: 1, end: 2)])
    }

    @Test func untimedFirstWordAnchorsAtFallbackStart() {
        let words = TimedTokenizer.words(from: [piece("Um"), piece(" yes", 3, 3.4)], fallback: TimeSpan(start: 2.5, end: 4))
        #expect(words[0] == TimedWord(text: "Um", span: TimeSpan(start: 2.5, end: 2.5)))
        #expect(words[1].span == TimeSpan(start: 3, end: 3.4))
    }

    @Test func untimedLaterWordAnchorsAtPreviousWordEnd() {
        let words = TimedTokenizer.words(from: [piece("ok", 1, 1.3), piece(" then")], fallback: whole)
        #expect(words[1] == TimedWord(text: "then", span: TimeSpan(start: 1.3, end: 1.3)))
    }

    @Test func whitespaceOnlyGivesNoWords() {
        #expect(TimedTokenizer.words(from: [piece("  ", 0, 1), piece("\n")], fallback: whole).isEmpty)
    }

    @Test func joinedWordsReproduceTextWithCollapsedWhitespace() {
        let words = TimedTokenizer.words(from: [piece(" It's", 0, 0.3), piece("  3:30", 0.3, 0.8), piece(" p.m.", 0.8, 1.2)], fallback: whole)
        #expect(words.joinedText == "It's 3:30 p.m.")
    }
}
```

- [ ] **Step 2: Run the tests and confirm they fail**

Run: `xcrun swift test --package-path Packages/ZclackCore --filter TimedTokenizerTests`
Expected: build error `cannot find 'TimedTokenizer' in scope`.

- [ ] **Step 3: Implement**

```swift
import Foundation

/// Splits recognizer output into whitespace-delimited words, each timed by the audio ranges of
/// the text pieces its characters came from. Punctuation stays attached to its word, so joining
/// the words with single spaces reproduces the recognizer's text.
public enum TimedTokenizer {
    /// A run of recognizer text and the audio it covers (nil when the recognizer gave no time).
    public struct Piece: Sendable, Equatable {
        public var text: String
        public var span: TimeSpan?

        public init(text: String, span: TimeSpan?) {
            self.text = text
            self.span = span
        }
    }

    /// Words in order. A word with no timed characters gets a zero-length span at the end of the
    /// previous word, or at `fallback.start` for the first word.
    public static func words(from pieces: [Piece], fallback: TimeSpan) -> [TimedWord] {
        var words: [TimedWord] = []
        var text = ""
        var span: TimeSpan?

        func finishWord() {
            guard !text.isEmpty else { return }
            let anchor = words.last?.span.end ?? fallback.start
            words.append(TimedWord(text: text, span: span ?? TimeSpan(start: anchor, end: anchor)))
            text = ""
            span = nil
        }

        for piece in pieces {
            for character in piece.text {
                if character.isWhitespace {
                    finishWord()
                    continue
                }
                text.append(character)
                if let pieceSpan = piece.span {
                    span = span.map {
                        TimeSpan(start: min($0.start, pieceSpan.start), end: max($0.end, pieceSpan.end))
                    } ?? pieceSpan
                }
            }
        }
        finishWord()
        return words
    }
}
```

- [ ] **Step 4: Run the tests and confirm they pass**

Run: `xcrun swift test --package-path Packages/ZclackCore --filter TimedTokenizerTests`
Expected: `Test run with 7 tests passed`.

- [ ] **Step 5: Commit**

```bash
git add Packages/ZclackCore/Sources/ZclackCore/TimedTokenizer.swift Packages/ZclackCore/Tests/ZclackCoreTests/TimedTokenizerTests.swift
git commit -m "feat(core): time each recognizer word from its text pieces"
```

---

### Task 2: Transcript types and word-level merger

Spec §4.2 merge rules:
- Pass-2 segments replace the pass-1 words whose midpoint falls inside the audio pass 2 heard (`coverage`). Every other pass-1 word stays.
- Segments are ordered by time, so out-of-order results land in place.
- Up to 3 duplicated tokens at a seam between two adjacent segments are dropped.

In the Apple-only fallback, pass-1 final text counts as confirmed.

**Files:**
- Create: `Packages/ZclackCore/Sources/ZclackCore/TranscriptTypes.swift`
- Create: `Packages/ZclackCore/Sources/ZclackCore/TranscriptMerger.swift`
- Test: `Packages/ZclackCore/Tests/ZclackCoreTests/TranscriptMergerTests.swift`

- [ ] **Step 1: Write the types (no logic to test-drive)**

`TranscriptTypes.swift`:

```swift
import Foundation

extension TimeSpan {
    public var midpoint: TimeInterval { (start + end) / 2 }
}

/// Pass-1 output with word timings (the app pipeline's pass 1).
public struct Pass1Result: Sendable, Equatable {
    /// The recognizer's text, verbatim.
    public var text: String
    public var words: [TimedWord]
    public var span: TimeSpan
    /// Final results will not change again; volatile ones are replaced by the next result.
    public var isFinal: Bool

    public init(text: String, words: [TimedWord], span: TimeSpan, isFinal: Bool) {
        self.text = text
        self.words = words
        self.span = span
        self.isFinal = isFinal
    }
}

/// Pass-2 text for one closed utterance. `coverage` is the audio pass 2 heard (the padded cut);
/// pass-1 words whose midpoint falls inside it are replaced by `text`.
public struct ConfirmedSegment: Sendable, Equatable {
    public var index: Int
    public var text: String
    public var coverage: TimeSpan

    public init(index: Int, text: String, coverage: TimeSpan) {
        self.index = index
        self.text = text
        self.coverage = coverage
    }
}

public enum TranscriptEvent: Sendable, Equatable {
    case pass1(Pass1Result)
    case pass2(ConfirmedSegment)
}

/// What the panel shows: runs of text, confirmed (primary color) or tentative (gray).
public struct TranscriptSnapshot: Sendable, Equatable {
    public enum Style: Sendable, Equatable {
        case confirmed
        case tentative
    }

    public struct Run: Sendable, Equatable {
        public var text: String
        public var style: Style

        public init(text: String, style: Style) {
            self.text = text
            self.style = style
        }
    }

    public var runs: [Run]

    public init(runs: [Run]) {
        self.runs = runs
    }

    public static let empty = TranscriptSnapshot(runs: [])

    public var isEmpty: Bool { runs.isEmpty }
    /// The text that would be inserted now.
    public var text: String { runs.map(\.text).joined(separator: " ") }
}
```

- [ ] **Step 2: Write the failing merger tests**

```swift
import Testing
@testable import ZclackCore

@Suite struct TranscriptMergerTests {
    private func w(_ text: String, _ start: Double, _ end: Double) -> TimedWord {
        TimedWord(text: text, span: TimeSpan(start: start, end: end))
    }
    private func pass1(_ words: [TimedWord], final: Bool) -> TranscriptEvent {
        let span = TimeSpan(start: words.first?.span.start ?? 0, end: words.last?.span.end ?? 0)
        return .pass1(Pass1Result(text: words.joinedText, words: words, span: span, isFinal: final))
    }
    private func seg(_ index: Int, _ text: String, _ start: Double, _ end: Double) -> TranscriptEvent {
        .pass2(ConfirmedSegment(index: index, text: text, coverage: TimeSpan(start: start, end: end)))
    }
    private func merged(_ events: [TranscriptEvent], fallback: Bool = false) -> TranscriptSnapshot {
        var merger = TranscriptMerger(pass1FinalIsConfirmed: fallback)
        events.forEach { merger.apply($0) }
        return merger.snapshot
    }

    @Test func volatileTextIsTentative() {
        let snapshot = merged([pass1([w("hello", 0, 0.4), w("world", 0.5, 0.9)], final: false)])
        #expect(snapshot.runs == [.init(text: "hello world", style: .tentative)])
    }

    @Test func newerVolatileReplacesOlder() {
        let snapshot = merged([
            pass1([w("hell", 0, 0.4)], final: false),
            pass1([w("hello", 0, 0.4), w("there", 0.5, 0.9)], final: false),
        ])
        #expect(snapshot.text == "hello there")
    }

    @Test func finalDropsVolatileWordsItCovers() {
        let snapshot = merged([
            pass1([w("hello", 0, 0.4), w("wor", 0.5, 0.9)], final: false),
            pass1([w("Hello", 0, 0.4), w("world.", 0.5, 1.0)], final: true),
        ])
        #expect(snapshot.text == "Hello world.")
    }

    @Test func finalThenVolatileReadsInOrder() {
        let snapshot = merged([
            pass1([w("Hello", 0, 0.4), w("world.", 0.5, 1.0)], final: true),
            pass1([w("how", 1.2, 1.4), w("are", 1.5, 1.8)], final: false),
        ])
        #expect(snapshot.runs == [.init(text: "Hello world. how are", style: .tentative)])
    }

    @Test func pass2ReplacesWordsWhoseMidpointItCovers() {
        let snapshot = merged([
            pass1([w("I", 0, 0.4), w("scream", 0.4, 1.0), w("today", 1.1, 1.5)], final: true),
            seg(0, "Ice cream", 0, 1.05),
        ])
        #expect(snapshot.runs == [.init(text: "Ice cream", style: .confirmed), .init(text: "today", style: .tentative)])
    }

    @Test func straddlingWordsAreAssignedByMidpoint() {
        let kept = merged([pass1([w("late", 0.9, 1.3)], final: true), seg(0, "Early.", 0, 1.0)])
        #expect(kept.text == "Early. late")
        let replaced = merged([pass1([w("early", 0.8, 1.1)], final: true), seg(0, "Early.", 0, 1.0)])
        #expect(replaced.text == "Early.")
    }

    @Test func outOfOrderSegmentsLandInTimeOrder() {
        let snapshot = merged([seg(1, "Second.", 2, 3), seg(0, "First.", 0, 1)])
        #expect(snapshot.runs == [.init(text: "First. Second.", style: .confirmed)])
    }

    @Test func emptySegmentRemovesTheWordsItCovers() {
        let snapshot = merged([pass1([w("uh", 0.2, 0.4)], final: true), seg(0, "", 0, 1)])
        #expect(snapshot.isEmpty)
    }

    @Test func duplicatedSeamTokensAreDropped() {
        let snapshot = merged([seg(0, "we went to the", 0, 1), seg(1, "the store", 1, 2)])
        #expect(snapshot.text == "we went to the store")
    }

    @Test func seamOverlapIgnoresCaseAndPunctuation() {
        #expect(TranscriptMerger.seamOverlap(["a", "b", "c"], ["b", "c", "d"]) == 2)
        #expect(TranscriptMerger.seamOverlap(["Hello", "there."], ["There,", "friend"]) == 1)
        #expect(TranscriptMerger.seamOverlap(["x"], ["y"]) == 0)
        #expect(TranscriptMerger.seamOverlap([], ["y"]) == 0)
        #expect(TranscriptMerger.seamOverlap(["—"], ["—"]) == 0) // punctuation-only tokens never match
    }

    @Test func fallbackModeTreatsPass1FinalAsConfirmed() {
        let snapshot = merged([
            pass1([w("Done.", 0, 0.5)], final: true),
            pass1([w("and", 0.6, 0.8)], final: false),
        ], fallback: true)
        #expect(snapshot.runs == [.init(text: "Done.", style: .confirmed), .init(text: "and", style: .tentative)])
    }
}
```

- [ ] **Step 3: Run the tests and confirm they fail**

Run: `xcrun swift test --package-path Packages/ZclackCore --filter TranscriptMergerTests`
Expected: build error `cannot find 'TranscriptMerger' in scope`.

- [ ] **Step 4: Implement `TranscriptMerger.swift`**

```swift
import Foundation

/// Builds what the panel shows and what gets inserted (spec §4.2). Pass-2 segments replace the
/// pass-1 words whose midpoint falls inside the audio pass 2 heard; every other pass-1 word
/// stays. Segments are ordered by time, so out-of-order pass-2 results land in place.
public struct TranscriptMerger: Sendable {
    /// True for the Apple-only fallback, where pass-1 final text is the final text.
    public let pass1FinalIsConfirmed: Bool
    private var finalWords: [TimedWord] = []
    private var finalEnd: TimeInterval = 0
    private var volatileWords: [TimedWord] = []
    private var segments: [Int: ConfirmedSegment] = [:]

    public init(pass1FinalIsConfirmed: Bool) {
        self.pass1FinalIsConfirmed = pass1FinalIsConfirmed
    }

    public mutating func apply(_ event: TranscriptEvent) {
        switch event {
        case .pass1(let result) where result.isFinal:
            finalWords.append(contentsOf: result.words)
            finalEnd = max(finalEnd, result.span.end)
            volatileWords.removeAll { $0.span.midpoint < finalEnd }
        case .pass1(let result):
            volatileWords = result.words.filter { $0.span.midpoint >= finalEnd }
        case .pass2(let segment):
            segments[segment.index] = segment
        }
    }

    public var snapshot: TranscriptSnapshot {
        let ordered = segments.values.sorted { ($0.coverage.start, $0.index) < ($1.coverage.start, $1.index) }
        let finalStyle: TranscriptSnapshot.Style = pass1FinalIsConfirmed ? .confirmed : .tentative

        var pieces = ordered.map {
            Piece(start: $0.coverage.start, tokens: Self.tokens($0.text), style: .confirmed, isSegment: true)
        }
        for word in finalWords where !Self.isCovered(word, by: ordered) {
            pieces.append(Piece(start: word.span.start, tokens: [word.text], style: finalStyle, isSegment: false))
        }
        for word in volatileWords where !Self.isCovered(word, by: ordered) {
            pieces.append(Piece(start: word.span.start, tokens: [word.text], style: .tentative, isSegment: false))
        }
        // Stable sort: equal start times keep insertion order (segments, then finals, then volatile).
        let sorted = pieces.enumerated()
            .sorted { ($0.element.start, $0.offset) < ($1.element.start, $1.offset) }
            .map(\.element)

        var runs: [TranscriptSnapshot.Run] = []
        var previousSegmentTokens: [String]?
        for piece in sorted {
            var tokens = piece.tokens
            if piece.isSegment, let previous = previousSegmentTokens {
                tokens.removeFirst(Self.seamOverlap(previous, tokens))
            }
            previousSegmentTokens = piece.isSegment ? piece.tokens : nil
            guard !tokens.isEmpty else { continue }
            let text = tokens.joined(separator: " ")
            if let last = runs.last, last.style == piece.style {
                runs[runs.count - 1].text += " " + text
            } else {
                runs.append(TranscriptSnapshot.Run(text: text, style: piece.style))
            }
        }
        return TranscriptSnapshot(runs: runs)
    }

    /// How many tokens at the start of `right` repeat the end of `left` (at most `maxTokens`),
    /// compared without case or punctuation. Punctuation-only tokens never match.
    static func seamOverlap(_ left: [String], _ right: [String], maxTokens: Int = 3) -> Int {
        let limit = min(maxTokens, left.count, right.count)
        guard limit > 0 else { return 0 }
        for count in stride(from: limit, through: 1, by: -1) {
            let tail = left.suffix(count).map(comparable)
            let head = right.prefix(count).map(comparable)
            if tail == head, !tail.contains("") { return count }
        }
        return 0
    }

    private static func comparable(_ token: String) -> String {
        String(token.lowercased().filter { $0.isLetter || $0.isNumber })
    }

    private static func tokens(_ text: String) -> [String] {
        text.split(whereSeparator: \.isWhitespace).map(String.init)
    }

    private static func isCovered(_ word: TimedWord, by segments: [ConfirmedSegment]) -> Bool {
        let mid = word.span.midpoint
        return segments.contains { $0.coverage.start <= mid && mid < $0.coverage.end }
    }

    private struct Piece {
        var start: TimeInterval
        var tokens: [String]
        var style: TranscriptSnapshot.Style
        var isSegment: Bool
    }
}
```

- [ ] **Step 5: Run the tests and confirm they pass**

Run: `xcrun swift test --package-path Packages/ZclackCore --filter TranscriptMergerTests`
Expected: `Test run with 11 tests passed`.

- [ ] **Step 6: Commit**

```bash
git add Packages/ZclackCore/Sources/ZclackCore/TranscriptTypes.swift Packages/ZclackCore/Sources/ZclackCore/TranscriptMerger.swift Packages/ZclackCore/Tests/ZclackCoreTests/TranscriptMergerTests.swift
git commit -m "feat(core): word-level merge of pass-1 and pass-2 text"
```

---

### Task 3: Segment coverage and 20 s force-cut

`SegmentJob` gains `coverage`, the exact audio range sent to pass 2, which the merger needs. Spec §4.2: an utterance still open after 20 s is cut at its quietest 20 ms frame. The search window is the last quarter of the utterance (the last 5 s at 20 s), and the utterance continues from the cut with no padding on either side of it. `TwoPassPipeline` (spike only) never calls the force-cut, so its behavior does not change.

**Files:**
- Modify: `Packages/ZclackCore/Sources/ZclackCore/Segmentation.swift`
- Test: `Packages/ZclackCore/Tests/ZclackCoreTests/SegmentCoverageTests.swift`

- [ ] **Step 1: Write the failing tests**

```swift
import Testing
@testable import ZclackCore

@Suite struct SegmentCoverageTests {
    /// Constant 0.5 tone with optional digital silence over `quiet` (seconds).
    private func tone(seconds: Double, quiet: ClosedRange<Double>? = nil) -> SampleBuffer {
        let rate = Double(AudioChunk.sampleRate)
        let samples: [Float] = (0..<Int(seconds * rate)).map { index in
            if let quiet, quiet.contains(Double(index) / rate) { return 0 }
            return 0.5
        }
        var buffer = SampleBuffer()
        for chunk in AudioChunk.split(samples) { buffer.append(chunk) }
        return buffer
    }

    @Test func coverageIsThePaddedAudioSentToPass2() throws {
        var cutter = SegmentCutter(padding: 0.2)
        let buffer = tone(seconds: 3)
        _ = cutter.handle(.speechStart(1.0), buffer: buffer)
        let job = cutter.handle(.speechEnd(2.0), buffer: buffer)
        let coverage = try #require(job?.coverage)
        #expect(abs(coverage.start - 0.8) < 1e-9 && abs(coverage.end - 2.2) < 1e-9)
        #expect(job?.samples.count == 22_400)
    }

    @Test func quietestTimeFindsTheSilentFrame() {
        let buffer = tone(seconds: 3, quiet: 1.80...1.90)
        let time = buffer.quietestTime(from: 1.5, to: 2.0)
        #expect(abs(time - 1.81) < 0.000_1)
    }

    @Test func quietestTimeOnTooShortRangeReturnsEnd() {
        #expect(tone(seconds: 1).quietestTime(from: 0.5, to: 0.51) == 0.51)
    }

    @Test func noForceCutBeforeMaxDuration() {
        var cutter = SegmentCutter(padding: 0.2, maxDuration: 20)
        let buffer = tone(seconds: 19.9)
        _ = cutter.handle(.speechStart(0), buffer: buffer)
        #expect(cutter.forceCutIfNeeded(buffer: buffer) == nil)
        #expect(cutter.isOpen)
    }

    @Test func longUtteranceIsCutAtItsQuietestFrameAndContinues() throws {
        var cutter = SegmentCutter(padding: 0.2, maxDuration: 20)
        let buffer = tone(seconds: 21, quiet: 17.0...17.1)
        _ = cutter.handle(.speechStart(0), buffer: buffer)
        let first = try #require(cutter.forceCutIfNeeded(buffer: buffer))
        #expect(abs(first.span.end - 17.01) < 0.000_1)
        #expect(first.coverage.start == 0)
        #expect(first.coverage.end == first.span.end) // no padding at a forced cut
        #expect(cutter.isOpen)
        let rest = try #require(cutter.finish(buffer: buffer))
        #expect(rest.index == 1)
        #expect(rest.coverage.start == first.coverage.end)
        #expect(rest.coverage.end == 21)
    }
}
```

- [ ] **Step 2: Run the tests and confirm they fail**

Run: `xcrun swift test --package-path Packages/ZclackCore --filter SegmentCoverageTests`
Expected: build errors for `coverage`, `quietestTime`, `maxDuration`, and `forceCutIfNeeded`.

- [ ] **Step 3: Implement.** Replace `SegmentJob` and `SegmentCutter` in `Segmentation.swift` (keep `SampleBuffer` as is), then add the `quietestTime` extension below them:

```swift
/// One closed utterance, ready for pass 2.
public struct SegmentJob: Sendable, Equatable {
    public let index: Int
    /// Speech span reported by the detector (or the forced cut).
    public let span: TimeSpan
    /// The audio range in `samples`: the span plus padding, clipped to earlier cuts and the buffer.
    public let coverage: TimeSpan
    /// Padded audio for pass 2.
    public let samples: [Float]
}

/// Turns detector boundaries into padded, non-overlapping audio segments.
public struct SegmentCutter: Sendable {
    public let padding: TimeInterval
    /// Spec §4.2: an utterance still open this long is force-cut at its quietest frame.
    public let maxDuration: TimeInterval
    private var openStart: TimeInterval?
    private var lastCutEnd: TimeInterval = 0
    private var nextIndex = 0

    public init(padding: TimeInterval = 0.2, maxDuration: TimeInterval = 20) {
        self.padding = padding
        self.maxDuration = maxDuration
    }

    public var isOpen: Bool { openStart != nil }

    public mutating func handle(_ boundary: UtteranceBoundary, buffer: SampleBuffer) -> SegmentJob? {
        switch boundary {
        case .speechStart(let time):
            if openStart == nil { openStart = time }
            return nil
        case .speechEnd(let time):
            return close(at: time, buffer: buffer, padEnd: true)
        }
    }

    /// Closes an utterance still open when audio ends.
    public mutating func finish(buffer: SampleBuffer) -> SegmentJob? {
        close(at: buffer.duration, buffer: buffer, padEnd: true)
    }

    /// If the open utterance has run for `maxDuration`, cuts it at the quietest frame in its
    /// last quarter and keeps the utterance open from the cut.
    public mutating func forceCutIfNeeded(buffer: SampleBuffer) -> SegmentJob? {
        guard let start = openStart, buffer.duration - start >= maxDuration else { return nil }
        let windowEnd = start + maxDuration
        let cut = buffer.quietestTime(from: windowEnd - maxDuration / 4, to: windowEnd)
        let job = close(at: cut, buffer: buffer, padEnd: false)
        openStart = cut
        return job
    }

    private mutating func close(at end: TimeInterval, buffer: SampleBuffer, padEnd: Bool) -> SegmentJob? {
        guard let start = openStart else { return nil }
        openStart = nil
        let from = max(start - padding, lastCutEnd)
        let to = min(padEnd ? end + padding : end, buffer.duration)
        lastCutEnd = to
        let job = SegmentJob(
            index: nextIndex,
            span: TimeSpan(start: start, end: end),
            coverage: TimeSpan(start: from, end: to),
            samples: buffer.slice(from: from, to: to)
        )
        nextIndex += 1
        return job
    }
}

extension SampleBuffer {
    /// Center of the quietest `frame`-long window (lowest energy) in [start, end), with frames
    /// aligned to `start`. Returns `end` when the range holds less than one frame.
    public func quietestTime(from start: TimeInterval, to end: TimeInterval, frame: TimeInterval = 0.02) -> TimeInterval {
        let rate = Double(AudioChunk.sampleRate)
        let frameSamples = max(1, Int((frame * rate).rounded()))
        let lo = max(0, Int((start * rate).rounded()))
        let hi = min(samples.count, Int((end * rate).rounded()))
        guard hi - lo >= frameSamples else { return end }
        var best = lo
        var bestEnergy = Float.infinity
        var index = lo
        while index + frameSamples <= hi {
            var energy: Float = 0
            for sample in samples[index..<(index + frameSamples)] { energy += sample * sample }
            if energy < bestEnergy {
                bestEnergy = energy
                best = index
            }
            index += frameSamples
        }
        return Double(best + frameSamples / 2) / rate
    }
}
```

- [ ] **Step 4: Run the new and existing segmentation and pipeline tests**

Run: `xcrun swift test --package-path Packages/ZclackCore`
Expected: all tests pass, including the existing `SegmentationTests` and `TwoPassPipelineTests`, whose behavior must not change.

- [ ] **Step 5: Commit**

```bash
git add Packages/ZclackCore/Sources/ZclackCore/Segmentation.swift Packages/ZclackCore/Tests/ZclackCoreTests/SegmentCoverageTests.swift
git commit -m "feat(core): record segment coverage and force-cut utterances at 20 s"
```

---

### Task 4: DictationPipeline

This is the app's pipeline: pass 1 emits timed results, and an optional refinement stage (detector + pass 2) runs alongside it. Spec §4.1 requires that a failing stage leave the best text it has. So a pass-2 error skips only that segment, and a detector error stops refining while pass 1 keeps running. Cancellation still propagates. `TwoPassPipeline` stays as is for the spike.

**Files:**
- Create: `Packages/ZclackCore/Sources/ZclackCore/DictationPipeline.swift`
- Test: `Packages/ZclackCore/Tests/ZclackCoreTests/DictationPipelineTests.swift`

- [ ] **Step 1: Write the failing tests**

```swift
import Foundation
import Synchronization
import Testing
@testable import ZclackCore

/// One final word per chunk, timed to the chunk.
private struct ChunkWords: TimedStreamingRecognizer {
    func prepare() async throws {}
    func runTimed(audio: AsyncStream<AudioChunk>, emit: @escaping @Sendable (Pass1Result) -> Void) async throws {
        for await chunk in audio {
            let span = TimeSpan(start: chunk.startTime, end: chunk.endTime)
            let word = TimedWord(text: "w\(chunk.startSample / 1600)", span: span)
            emit(Pass1Result(text: word.text, words: [word], span: span, isFinal: true))
        }
    }
}

private actor Script: UtteranceDetector {
    let boundaries: [Int: [UtteranceBoundary]]
    let failAt: Int?
    init(_ boundaries: [Int: [UtteranceBoundary]], failAt: Int? = nil) {
        self.boundaries = boundaries
        self.failAt = failAt
    }
    func prepare() async throws {}
    func process(_ chunk: AudioChunk) async throws -> [UtteranceBoundary] {
        if chunk.startSample == failAt { throw ScriptedFailure() }
        return boundaries[chunk.startSample] ?? []
    }
    func flush() async -> [UtteranceBoundary] { [] }
}

private struct ScriptedFailure: Error {}

private actor Pass2: SegmentRecognizer {
    var calls = 0
    let failFirst: Bool
    init(failFirst: Bool = false) { self.failFirst = failFirst }
    func prepare() async throws {}
    func transcribe(samples: [Float]) async throws -> String {
        calls += 1
        if failFirst, calls == 1 { throw ScriptedFailure() }
        return "seg\(samples.count)"
    }
}

private final class Collected: Sendable {
    private let events = Mutex<[TranscriptEvent]>([])
    func add(_ event: TranscriptEvent) { events.withLock { $0.append(event) } }
    var all: [TranscriptEvent] { events.withLock { $0 } }
    var pass1Count: Int { all.filter { if case .pass1 = $0 { true } else { false } }.count }
    var segments: [ConfirmedSegment] {
        all.compactMap { if case .pass2(let segment) = $0 { segment } else { nil } }
    }
}

@Suite struct DictationPipelineTests {
    private func run(_ pipeline: DictationPipeline, samples: [Float]) async throws -> Collected {
        let collected = Collected()
        try await pipeline.run(audio: .of(AudioChunk.split(samples))) { collected.add($0) }
        return collected
    }

    @Test func withoutRefinementOnlyPass1Runs() async throws {
        let pipeline = DictationPipeline(pass1: ChunkWords(), refinement: nil)
        #expect(!pipeline.refines)
        let out = try await run(pipeline, samples: Array(repeating: 0, count: 16_000))
        #expect(out.pass1Count == 10)
        #expect(out.segments.isEmpty)
    }

    @Test func closedUtteranceIsConfirmedWithItsCoverage() async throws {
        let detector = Script([0: [.speechStart(0)], 8_000: [.speechEnd(0.5)]])
        let pipeline = DictationPipeline(pass1: ChunkWords(), refinement: .init(detector: detector, pass2: Pass2()))
        #expect(pipeline.refines)
        let out = try await run(pipeline, samples: Array(repeating: 0, count: 16_000))
        #expect(out.pass1Count == 10)
        // Cut when chunk 5 arrives: 0.6 s buffered, so the 0.2 s end padding is clipped to 0.6 s.
        #expect(out.segments == [ConfirmedSegment(index: 0, text: "seg9600", coverage: TimeSpan(start: 0, end: 0.6))])
    }

    @Test func failedSegmentIsSkippedAndLaterSegmentsStillConfirm() async throws {
        let detector = Script([
            0: [.speechStart(0)], 4_800: [.speechEnd(0.3)],
            9_600: [.speechStart(0.6)], 12_800: [.speechEnd(0.8)],
        ])
        let pipeline = DictationPipeline(pass1: ChunkWords(), refinement: .init(detector: detector, pass2: Pass2(failFirst: true)))
        let out = try await run(pipeline, samples: Array(repeating: 0, count: 16_000))
        #expect(out.pass1Count == 10)
        #expect(out.segments.map(\.index) == [1])
        let coverage = try #require(out.segments.first?.coverage)
        #expect(abs(coverage.start - 0.4) < 1e-9 && abs(coverage.end - 0.9) < 1e-9)
    }

    @Test func detectorFailureKeepsPass1Running() async throws {
        let detector = Script([0: [.speechStart(0)]], failAt: 4_800)
        let pipeline = DictationPipeline(pass1: ChunkWords(), refinement: .init(detector: detector, pass2: Pass2()))
        let out = try await run(pipeline, samples: Array(repeating: 0, count: 16_000))
        #expect(out.pass1Count == 10)
        #expect(out.segments.isEmpty)
    }

    @Test func longUtteranceIsForceCutIntoContiguousSegments() async throws {
        // 3 s of tone with silence at 1.8–1.9 s; max segment 2 s searches 1.5–2.0 s.
        let samples: [Float] = (0..<48_000).map { (28_800..<30_400).contains($0) ? 0 : 0.5 }
        let detector = Script([0: [.speechStart(0)]])
        let pipeline = DictationPipeline(pass1: ChunkWords(), refinement: .init(detector: detector, pass2: Pass2()), maxSegment: 2)
        let out = try await run(pipeline, samples: samples)
        #expect(out.segments.map(\.index) == [0, 1])
        #expect(abs(out.segments[0].coverage.end - 1.81) < 0.000_1)
        #expect(out.segments[1].coverage.start == out.segments[0].coverage.end)
        #expect(out.segments[1].coverage.end == 3)
    }
}
```

- [ ] **Step 2: Run the tests and confirm they fail**

Run: `xcrun swift test --package-path Packages/ZclackCore --filter DictationPipelineTests`
Expected: build errors for `TimedStreamingRecognizer` and `DictationPipeline`.

- [ ] **Step 3: Implement `DictationPipeline.swift`**

```swift
import Foundation

/// Pass 1 with word timings, for the app's transcript merge.
public protocol TimedStreamingRecognizer: Sendable {
    /// Loads models. Must not touch the network.
    func prepare() async throws
    func runTimed(audio: AsyncStream<AudioChunk>, emit: @escaping @Sendable (Pass1Result) -> Void) async throws
}

/// What a dictation session runs: audio in, transcript events out.
public protocol DictationRecognizer: Sendable {
    /// True when pass 2 confirms the text; false when pass-1 final text is the final text.
    var refines: Bool { get }
    func run(audio: AsyncStream<AudioChunk>, emit: @escaping @Sendable (TranscriptEvent) -> Void) async throws
}

/// The app's pipeline (ADR-008 pipeline B). Pass 1 streams timed words. With a refinement stage,
/// the detector closes utterances and pass 2 re-transcribes each one; without it (pipeline A
/// fallback), pass-1 final text is the final text. Spec §4.1: a failed pass-2 segment is skipped
/// and keeps its pass-1 words; a failed detector stops refining. Pass 2 never blocks pass 1.
public struct DictationPipeline: DictationRecognizer {
    public struct Refinement: Sendable {
        public let detector: any UtteranceDetector
        public let pass2: any SegmentRecognizer

        public init(detector: any UtteranceDetector, pass2: any SegmentRecognizer) {
            self.detector = detector
            self.pass2 = pass2
        }
    }

    let pass1: any TimedStreamingRecognizer
    let refinement: Refinement?
    let padding: TimeInterval
    let maxSegment: TimeInterval

    public init(
        pass1: any TimedStreamingRecognizer,
        refinement: Refinement?,
        padding: TimeInterval = 0.2,
        maxSegment: TimeInterval = 20
    ) {
        self.pass1 = pass1
        self.refinement = refinement
        self.padding = padding
        self.maxSegment = maxSegment
    }

    public var refines: Bool { refinement != nil }

    public func run(audio: AsyncStream<AudioChunk>, emit: @escaping @Sendable (TranscriptEvent) -> Void) async throws {
        let pass1 = self.pass1
        guard let refinement else {
            try await pass1.runTimed(audio: audio) { emit(.pass1($0)) }
            return
        }
        let (pass1Audio, pass1Input) = AsyncStream<AudioChunk>.makeStream()
        let (jobs, jobInput) = AsyncStream<SegmentJob>.makeStream()
        let padding = self.padding
        let maxSegment = self.maxSegment

        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask {
                try await pass1.runTimed(audio: pass1Audio) { emit(.pass1($0)) }
            }
            group.addTask {
                for await job in jobs {
                    guard !job.samples.isEmpty else { continue }
                    let text: String
                    do {
                        text = try await refinement.pass2.transcribe(samples: job.samples)
                    } catch let error where !(error is CancellationError) {
                        continue // keep this segment's pass-1 words
                    }
                    emit(.pass2(ConfirmedSegment(index: job.index, text: text, coverage: job.coverage)))
                }
            }
            group.addTask {
                defer {
                    pass1Input.finish()
                    jobInput.finish()
                }
                var buffer = SampleBuffer()
                var cutter = SegmentCutter(padding: padding, maxDuration: maxSegment)
                var detecting = true
                for await chunk in audio {
                    pass1Input.yield(chunk)
                    guard detecting else { continue }
                    buffer.append(chunk)
                    do {
                        for boundary in try await refinement.detector.process(chunk) {
                            if let job = cutter.handle(boundary, buffer: buffer) { jobInput.yield(job) }
                        }
                    } catch let error where !(error is CancellationError) {
                        detecting = false // pass 1 keeps going; the open utterance keeps pass-1 text
                        continue
                    }
                    if let job = cutter.forceCutIfNeeded(buffer: buffer) { jobInput.yield(job) }
                }
                pass1Input.finish()
                guard detecting else { return }
                for boundary in await refinement.detector.flush() {
                    if let job = cutter.handle(boundary, buffer: buffer) { jobInput.yield(job) }
                }
                if let job = cutter.finish(buffer: buffer) { jobInput.yield(job) }
            }
            // First error exits the body, which cancels the sibling tasks.
            for try await _ in group {}
        }
    }
}
```

- [ ] **Step 4: Run the tests and confirm they pass**

Run: `xcrun swift test --package-path Packages/ZclackCore --filter DictationPipelineTests`
Expected: `Test run with 5 tests passed`.

- [ ] **Step 5: Commit**

```bash
git add Packages/ZclackCore/Sources/ZclackCore/DictationPipeline.swift Packages/ZclackCore/Tests/ZclackCoreTests/DictationPipelineTests.swift
git commit -m "feat(core): app dictation pipeline with fault-tolerant refinement"
```

---

### Task 5: Hotkey gesture

A pure reducer turns hotkey press and release into start and stop. While the key is held, Carbon may repeat press events; only the first one counts.

**Files:**
- Create: `Packages/ZclackCore/Sources/ZclackCore/HotkeyGesture.swift`
- Test: `Packages/ZclackCore/Tests/ZclackCoreTests/HotkeyGestureTests.swift`

- [ ] **Step 1: Write the failing tests**

```swift
import Testing
@testable import ZclackCore

@Suite struct HotkeyGestureTests {
    @Test func holdToTalkStartsOnPressAndStopsOnRelease() {
        var gesture = HotkeyGesture(mode: .holdToTalk)
        #expect(gesture.pressed(isDictating: false) == .start)
        #expect(gesture.released(isDictating: true) == .stop)
    }

    @Test func repeatedPressWhileHeldIsIgnored() {
        var gesture = HotkeyGesture(mode: .holdToTalk)
        #expect(gesture.pressed(isDictating: false) == .start)
        #expect(gesture.pressed(isDictating: true) == nil)
        #expect(gesture.released(isDictating: true) == .stop)
    }

    @Test func holdReleaseWhenNotDictatingDoesNothing() {
        var gesture = HotkeyGesture(mode: .holdToTalk)
        _ = gesture.pressed(isDictating: true) // dictation was started from the menu
        #expect(gesture.released(isDictating: false) == nil)
    }

    @Test func toggleStartsThenStopsOnPresses() {
        var gesture = HotkeyGesture(mode: .toggle)
        #expect(gesture.pressed(isDictating: false) == .start)
        #expect(gesture.released(isDictating: true) == nil)
        #expect(gesture.pressed(isDictating: true) == .stop)
        #expect(gesture.released(isDictating: false) == nil)
    }

    @Test func releaseWithoutPressIsIgnored() {
        var gesture = HotkeyGesture(mode: .holdToTalk)
        #expect(gesture.released(isDictating: true) == nil)
    }

    @Test func modeRawValuesAreStable() {
        // Persisted in UserDefaults by the app.
        #expect(HotkeyMode.holdToTalk.rawValue == "holdToTalk")
        #expect(HotkeyMode.toggle.rawValue == "toggle")
    }
}
```

- [ ] **Step 2: Run the tests and confirm they fail**

Run: `xcrun swift test --package-path Packages/ZclackCore --filter HotkeyGestureTests`
Expected: build error `cannot find 'HotkeyGesture' in scope`.

- [ ] **Step 3: Implement**

```swift
import Foundation

public enum HotkeyMode: String, CaseIterable, Sendable {
    case holdToTalk
    case toggle
}

/// Turns hotkey press and release into start and stop. Holding the key can repeat press
/// events; only the first counts until the release.
public struct HotkeyGesture: Sendable {
    public enum Action: Sendable, Equatable {
        case start
        case stop
    }

    public var mode: HotkeyMode
    private var isDown = false

    public init(mode: HotkeyMode) {
        self.mode = mode
    }

    public mutating func pressed(isDictating: Bool) -> Action? {
        guard !isDown else { return nil }
        isDown = true
        switch mode {
        case .holdToTalk: return isDictating ? nil : .start
        case .toggle: return isDictating ? .stop : .start
        }
    }

    public mutating func released(isDictating: Bool) -> Action? {
        guard isDown else { return nil }
        isDown = false
        return mode == .holdToTalk && isDictating ? .stop : nil
    }
}
```

- [ ] **Step 4: Run the tests and confirm they pass**

Run: `xcrun swift test --package-path Packages/ZclackCore --filter HotkeyGestureTests`
Expected: `Test run with 6 tests passed`.

- [ ] **Step 5: Commit**

```bash
git add Packages/ZclackCore/Sources/ZclackCore/HotkeyGesture.swift Packages/ZclackCore/Tests/ZclackCoreTests/HotkeyGestureTests.swift
git commit -m "feat(core): hold-to-talk and toggle hotkey gesture"
```

---

### Task 6: DictationSession

The session state machine (spec §3.3, §4) runs `idle → listening → finishing → idle`. It enters `draining` when text was delivered but the pipeline run has not ended yet. Behavior:

- **Stop:** stops the microphone, then waits at most `stopDeadline` (1.5 s) for the pipeline. It then inserts the merged text: confirmed where pass 2 finished, pass-1 text elsewhere.
- **Late events:** events arriving after the deadline are ignored.
- **Restart:** a new session cannot start until the previous run has ended, because the engines are shared actors.
- **Self-ending pipeline:** if the pipeline ends by itself while listening (an engine failed), the session stops the mic, inserts nothing, and calls `onUnexpectedEnd`.

**Files:**
- Create: `Packages/ZclackCore/Sources/ZclackCore/DictationSession.swift`
- Test: `Packages/ZclackCore/Tests/ZclackCoreTests/DictationSessionTests.swift`

- [ ] **Step 1: Write the failing tests**

```swift
import Foundation
import Testing
@testable import ZclackCore

private struct MicFailure: Error {}
private struct EngineFailure: Error {}

private final class FakeCapture: AudioCapture, @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: AsyncStream<AudioChunk>.Continuation?
    private var next = 0
    private var _starts = 0
    private var _stops = 0
    var failStart = false

    var starts: Int { lock.withLock { _starts } }
    var stops: Int { lock.withLock { _stops } }

    func start() throws -> AsyncStream<AudioChunk> {
        if failStart { throw MicFailure() }
        let (stream, continuation) = AsyncStream<AudioChunk>.makeStream()
        lock.withLock {
            self.continuation = continuation
            next = 0
            _starts += 1
        }
        return stream
    }

    func stop() {
        lock.withLock {
            _stops += 1
            continuation?.finish()
            continuation = nil
        }
    }

    /// Sends 100 ms of silence.
    func send() {
        lock.withLock {
            continuation?.yield(AudioChunk(samples: Array(repeating: 0, count: 1600), startSample: next))
            next += 1600
        }
    }
}

/// Holds a run open until `open()`.
private final class Gate: Sendable {
    private let stream: AsyncStream<Void>
    private let continuation: AsyncStream<Void>.Continuation
    init() { (stream, continuation) = AsyncStream<Void>.makeStream() }
    func open() { continuation.finish() }
    func wait() async { for await _ in stream {} }
}

private struct Scripted: DictationRecognizer {
    var refines = false
    var perChunk: [TranscriptEvent] = []
    var atEnd: [TranscriptEvent] = []
    var gate: Gate?
    var afterGate: [TranscriptEvent] = []
    var failImmediately = false

    func run(audio: AsyncStream<AudioChunk>, emit: @escaping @Sendable (TranscriptEvent) -> Void) async throws {
        if failImmediately { throw EngineFailure() }
        for await _ in audio { perChunk.forEach(emit) }
        atEnd.forEach(emit)
        if let gate { await gate.wait() }
        afterGate.forEach(emit)
    }
}

@MainActor
private final class RecordingInserter: TextInserter {
    var texts: [String] = []
    var outcome: InsertionOutcome = .pasted
    func insert(_ text: String) async -> InsertionOutcome {
        texts.append(text)
        return outcome
    }
}

private func final(_ text: String, _ start: Double, _ end: Double) -> TranscriptEvent {
    let span = TimeSpan(start: start, end: end)
    let words = TimedTokenizer.words(from: [.init(text: text, span: span)], fallback: span)
    return .pass1(Pass1Result(text: text, words: words, span: span, isFinal: true))
}

private func volatile(_ text: String, _ start: Double, _ end: Double) -> TranscriptEvent {
    let span = TimeSpan(start: start, end: end)
    let words = TimedTokenizer.words(from: [.init(text: text, span: span)], fallback: span)
    return .pass1(Pass1Result(text: text, words: words, span: span, isFinal: false))
}

@MainActor
private func eventually(_ condition: () -> Bool) async -> Bool {
    let clock = ContinuousClock()
    let end = clock.now + .seconds(2)
    while clock.now < end {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return condition()
}

@MainActor
@Suite struct DictationSessionTests {
    let capture = FakeCapture()
    let inserter = RecordingInserter()

    private func session(deadline: Duration = .milliseconds(1500)) -> DictationSession {
        DictationSession(capture: capture, inserter: inserter, stopDeadline: deadline)
    }

    @Test func stopInsertsTheMergedText() async throws {
        let session = session()
        #expect(session.start(with: Scripted(atEnd: [final("Hello world.", 0, 1)])))
        #expect(session.phase == .listening)
        capture.send()
        let result = try #require(await session.stop())
        #expect(result == DictationResult(text: "Hello world.", outcome: .pasted, hitDeadline: false, failure: nil))
        #expect(inserter.texts == ["Hello world."])
        #expect(session.phase == .idle)
        #expect(capture.stops == 1)
    }

    @Test func snapshotUpdatesWhileListening() async {
        let session = session()
        session.start(with: Scripted(perChunk: [volatile("hi", 0, 0.1)]))
        capture.send()
        #expect(await eventually { session.snapshot.text == "hi" })
        #expect(session.snapshot.runs.first?.style == .tentative)
        await session.stop()
    }

    @Test func secondStartWhileListeningIsRefused() async {
        let session = session()
        #expect(session.start(with: Scripted()))
        #expect(!session.start(with: Scripted()))
        #expect(capture.starts == 1)
        await session.stop()
    }

    @Test func emptyTranscriptInsertsNothing() async throws {
        let session = session()
        session.start(with: Scripted())
        let result = try #require(await session.stop())
        #expect(result.outcome == nil)
        #expect(inserter.texts.isEmpty)
    }

    @Test func pass2BeforeTheDeadlineReplacesPass1() async throws {
        let session = session()
        session.start(with: Scripted(refines: true, atEnd: [
            final("eye scream", 0, 1),
            .pass2(ConfirmedSegment(index: 0, text: "Ice cream", coverage: TimeSpan(start: 0, end: 1.2))),
        ]))
        let result = try #require(await session.stop())
        #expect(result.text == "Ice cream")
        #expect(!result.hitDeadline)
    }

    @Test func deadlineFallsBackToPass1TextAndBlocksRestartUntilTheRunEnds() async throws {
        let gate = Gate()
        let session = session(deadline: .milliseconds(100))
        session.start(with: Scripted(
            refines: true,
            atEnd: [final("rough text", 0, 1)],
            gate: gate,
            afterGate: [.pass2(ConfirmedSegment(index: 0, text: "late", coverage: TimeSpan(start: 0, end: 5)))]
        ))
        let result = try #require(await session.stop())
        #expect(result.text == "rough text")
        #expect(result.hitDeadline)
        #expect(session.phase == .draining)
        #expect(!session.start(with: Scripted()))

        gate.open()
        #expect(await eventually { session.phase == .idle })
        #expect(session.snapshot.text == "rough text") // the late pass-2 event was ignored
        #expect(session.lastResult?.text == "rough text")
        #expect(session.start(with: Scripted()))
        await session.stop()
    }

    @Test func pipelineFailureWhileListeningStopsTheMicAndInsertsNothing() async {
        let session = session()
        var ended: DictationResult?
        session.onUnexpectedEnd = { ended = $0 }
        session.start(with: Scripted(failImmediately: true))
        #expect(await eventually { session.phase == .idle })
        #expect(capture.stops == 1)
        #expect(inserter.texts.isEmpty)
        #expect(ended?.failure?.contains("EngineFailure") == true)
        #expect(session.lastResult == ended)
    }

    @Test func microphoneFailureRefusesToStart() {
        capture.failStart = true
        let session = session()
        #expect(!session.start(with: Scripted()))
        #expect(session.phase == .idle)
        #expect(session.lastResult?.failure?.contains("Microphone") == true)
    }
}
```

- [ ] **Step 2: Run the tests and confirm they fail**

Run: `xcrun swift test --package-path Packages/ZclackCore --filter DictationSessionTests`
Expected: build errors for `AudioCapture`, `TextInserter`, `DictationSession`, and the other new types.

- [ ] **Step 3: Implement `DictationSession.swift`**

```swift
import Foundation
import Observation
import Synchronization

/// Live audio for one session (the microphone, or a fake in tests).
public protocol AudioCapture: Sendable {
    func start() throws -> AsyncStream<AudioChunk>
    func stop()
}

public enum InsertionOutcome: Sendable, Equatable {
    case pasted
    /// Accessibility is not granted: the text was left on the clipboard for the user to paste.
    case copiedOnly
    /// Secure input (a password field) is active: nothing was inserted (spec §3.4).
    case blockedBySecureInput
}

@MainActor
public protocol TextInserter: AnyObject {
    func insert(_ text: String) async -> InsertionOutcome
}

public struct DictationResult: Sendable, Equatable {
    public var text: String
    /// nil when nothing was inserted (no text, or the pipeline failed while listening).
    public var outcome: InsertionOutcome?
    /// True when the stop deadline passed first, so unconfirmed audio used pass-1 text.
    public var hitDeadline: Bool
    /// Why the pipeline or microphone failed, if it did.
    public var failure: String?

    public init(text: String, outcome: InsertionOutcome?, hitDeadline: Bool, failure: String?) {
        self.text = text
        self.outcome = outcome
        self.hitDeadline = hitDeadline
        self.failure = failure
    }
}

/// One dictation at a time (spec §3.3, §4): start listening, merge transcript events into a
/// snapshot, and on stop wait at most `stopDeadline` for the pipeline before inserting the
/// best text available.
@MainActor
@Observable
public final class DictationSession {
    public enum Phase: Sendable, Equatable {
        case idle
        case listening
        case finishing
        /// Text was delivered, but the previous pipeline run is still winding down.
        case draining
    }

    public private(set) var phase: Phase = .idle
    public private(set) var snapshot: TranscriptSnapshot = .empty
    public private(set) var lastResult: DictationResult?
    /// Called when the pipeline stops by itself while listening (an engine failed).
    @ObservationIgnored public var onUnexpectedEnd: ((DictationResult) -> Void)?

    private let capture: any AudioCapture
    private let inserter: any TextInserter
    private let stopDeadline: Duration
    @ObservationIgnored private var merger = TranscriptMerger(pass1FinalIsConfirmed: false)
    @ObservationIgnored private var runTask: Task<Void, Never>?
    @ObservationIgnored private var consumeTask: Task<Void, Never>?
    @ObservationIgnored private var failure = RunFailure()
    @ObservationIgnored private var acceptingEvents = false
    @ObservationIgnored private var runFinished = true
    @ObservationIgnored private var generation = 0

    public init(capture: any AudioCapture, inserter: any TextInserter, stopDeadline: Duration = .milliseconds(1500)) {
        self.capture = capture
        self.inserter = inserter
        self.stopDeadline = stopDeadline
    }

    /// Starts listening. Returns false while a session is active or still draining, or if the
    /// microphone fails to start.
    @discardableResult
    public func start(with recognizer: any DictationRecognizer) -> Bool {
        guard phase == .idle, runFinished else { return false }
        let audio: AsyncStream<AudioChunk>
        do {
            audio = try capture.start()
        } catch {
            lastResult = DictationResult(text: "", outcome: nil, hitDeadline: false, failure: "Microphone: \(error)")
            return false
        }
        generation += 1
        let current = generation
        let failure = RunFailure()
        self.failure = failure
        merger = TranscriptMerger(pass1FinalIsConfirmed: !recognizer.refines)
        snapshot = .empty
        lastResult = nil
        acceptingEvents = true
        runFinished = false
        phase = .listening

        let (events, sink) = AsyncStream<TranscriptEvent>.makeStream()
        runTask = Task.detached {
            do {
                try await recognizer.run(audio: audio) { sink.yield($0) }
            } catch {
                failure.record(error)
            }
            sink.finish()
        }
        consumeTask = Task { [weak self] in
            for await event in events {
                guard let self else { return }
                guard self.generation == current, self.acceptingEvents else { continue }
                self.merger.apply(event)
                self.snapshot = self.merger.snapshot
            }
            self?.runEnded(generation: current)
        }
        return true
    }

    /// Stops listening and inserts the text. Returns nil if not listening.
    @discardableResult
    public func stop() async -> DictationResult? {
        guard phase == .listening, let runTask, let consumeTask else { return nil }
        phase = .finishing
        capture.stop()
        let finished = await Self.waitForCompletion(of: runTask, deadline: stopDeadline)
        if finished { await consumeTask.value } // apply every event the run produced
        acceptingEvents = false
        let text = merger.snapshot.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let outcome: InsertionOutcome? = text.isEmpty ? nil : await inserter.insert(text)
        let result = DictationResult(
            text: text, outcome: outcome, hitDeadline: !finished, failure: finished ? failure.value : nil)
        lastResult = result
        phase = runFinished ? .idle : .draining
        return result
    }

    private func runEnded(generation ended: Int) {
        guard ended == generation else { return }
        runFinished = true
        runTask = nil
        consumeTask = nil
        switch phase {
        case .listening:
            capture.stop()
            acceptingEvents = false
            let result = DictationResult(
                text: merger.snapshot.text.trimmingCharacters(in: .whitespacesAndNewlines),
                outcome: nil,
                hitDeadline: false,
                failure: failure.value ?? "Speech recognition stopped unexpectedly."
            )
            lastResult = result
            phase = .idle
            onUnexpectedEnd?(result)
        case .draining:
            phase = .idle
        case .idle, .finishing:
            break
        }
    }

    /// True if `task` finished before `deadline`.
    nonisolated static func waitForCompletion(of task: Task<Void, Never>, deadline: Duration) async -> Bool {
        let once = Once()
        return await withCheckedContinuation { continuation in
            Task {
                await task.value
                if once.claim() { continuation.resume(returning: true) }
            }
            Task {
                try? await Task.sleep(for: deadline)
                if once.claim() { continuation.resume(returning: false) }
            }
        }
    }
}

/// The pipeline run's error, shared between the run task and the session.
private final class RunFailure: Sendable {
    private let message = Mutex<String?>(nil)
    func record(_ error: any Error) { message.withLock { $0 = String(describing: error) } }
    var value: String? { message.withLock { $0 } }
}

private final class Once: Sendable {
    private let claimed = Mutex(false)
    /// True the first time only.
    func claim() -> Bool {
        claimed.withLock { flag in
            defer { flag = true }
            return !flag
        }
    }
}
```

- [ ] **Step 4: Run the tests and confirm they pass, then run the whole package**

Run: `xcrun swift test --package-path Packages/ZclackCore --filter DictationSessionTests`
Expected: `Test run with 8 tests passed`.
Run: `xcrun swift test --package-path Packages/ZclackCore`
Expected: all Core tests pass.

- [ ] **Step 5: Commit**

```bash
git add Packages/ZclackCore/Sources/ZclackCore/DictationSession.swift Packages/ZclackCore/Tests/ZclackCoreTests/DictationSessionTests.swift
git commit -m "feat(core): dictation session with 1.5 s stop deadline and pass-1 fallback"
```

---

### Task 7: Engine adapters: word-timed Apple results, microphone capture

`AppleStreamingRecognizer` gains `runTimed`, which emits `Pass1Result` with words timed from the attributed runs. `run` (used by the spike) keeps its exact behavior through a shared `analyze` loop. `MicrophoneSource` conforms to `AudioCapture`.

**Files:**
- Modify: `Packages/ZclackEngines/Sources/AppleSpeechEngine/AppleStreamingRecognizer.swift`
- Modify: `Packages/ZclackCore/Sources/ZclackAudio/MicrophoneSource.swift`
- Test: `Packages/ZclackEngines/Tests/AppleSpeechEngineTests/AppleTimedResultTests.swift`

- [ ] **Step 1: Write the failing test.** It needs no speech assets: it builds the attributed string by hand.

```swift
import CoreMedia
import Foundation
import Speech
import Testing
import ZclackCore
@testable import AppleSpeechEngine

@Suite struct AppleTimedResultTests {
    private func range(_ start: Double, _ end: Double) -> CMTimeRange {
        CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 1000), end: CMTime(seconds: end, preferredTimescale: 1000))
    }

    @Test func wordsAreTimedFromAttributedRuns() {
        var hello = AttributedString("Hello")
        hello.audioTimeRange = range(0, 0.4)
        var world = AttributedString(" world")
        world.audioTimeRange = range(0.5, 0.9)
        let period = AttributedString(".")

        let result = AppleStreamingRecognizer.pass1Result(text: hello + world + period, range: range(0, 1), isFinal: true)

        #expect(result.text == "Hello world.")
        #expect(result.words.map(\.text) == ["Hello", "world."])
        #expect(result.words[0].span == TimeSpan(start: 0, end: 0.4))
        #expect(result.words[1].span == TimeSpan(start: 0.5, end: 0.9))
        #expect(result.span == TimeSpan(start: 0, end: 1))
        #expect(result.isFinal)
    }

    @Test func invalidRunRangesAreTreatedAsUntimed() {
        var word = AttributedString("ok")
        word.audioTimeRange = .invalid
        let result = AppleStreamingRecognizer.pass1Result(text: word, range: range(2, 3), isFinal: false)
        #expect(result.words == [TimedWord(text: "ok", span: TimeSpan(start: 2, end: 2))])
    }
}
```

- [ ] **Step 2: Run the test and confirm it fails**

Run: `xcrun swift test --package-path Packages/ZclackEngines --filter AppleTimedResultTests`
Expected: build error `type 'AppleStreamingRecognizer' has no member 'pass1Result'`.

- [ ] **Step 3: Implement.** In `AppleStreamingRecognizer.swift`:
1. Add `TimedStreamingRecognizer` to the conformance: `public struct AppleStreamingRecognizer: StreamingRecognizer, TimedStreamingRecognizer`.
2. Replace the whole `run(audio:emit:)` method with the following. The body of `analyze` is the old `run` body; only the two `emit(...)` lines became one `onResult(...)` call.

```swift
    public func run(audio: AsyncStream<AudioChunk>, emit: @escaping @Sendable (RecognitionEvent) -> Void) async throws {
        try await analyze(audio: audio) { text, range, isFinal in
            let plain = String(text.characters)
            if isFinal {
                emit(.confirmed(text: plain, span: TimeSpan(range)))
            } else {
                emit(.hypothesis(text: plain, audioEnd: range.end.seconds))
            }
        }
    }

    public func runTimed(audio: AsyncStream<AudioChunk>, emit: @escaping @Sendable (Pass1Result) -> Void) async throws {
        try await analyze(audio: audio) { text, range, isFinal in
            emit(Self.pass1Result(text: text, range: range, isFinal: isFinal))
        }
    }

    /// Splits a result into words timed by its `audioTimeRange` runs.
    static func pass1Result(text: AttributedString, range: CMTimeRange, isFinal: Bool) -> Pass1Result {
        let span = TimeSpan(range)
        let pieces = text.runs.map { run in
            TimedTokenizer.Piece(
                text: String(text[run.range].characters),
                span: run.audioTimeRange.flatMap(TimeSpan.init(validating:))
            )
        }
        return Pass1Result(
            text: String(text.characters),
            words: TimedTokenizer.words(from: pieces, fallback: span),
            span: span,
            isFinal: isFinal
        )
    }

    /// Feeds `audio` to a fresh analyzer and reports each result's text, range and finality.
    private func analyze(
        audio: AsyncStream<AudioChunk>,
        onResult: @escaping @Sendable (AttributedString, CMTimeRange, Bool) -> Void
    ) async throws {
        let transcriber = makeTranscriber()
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
            throw AppleSpeechError.noCompatibleAudioFormat
        }
        let analyzer = SpeechAnalyzer(modules: [transcriber], options: options)
        try await analyzer.prepareToAnalyze(in: format)
        let converter = try PCMConverter(from: AudioFormats.pipeline, to: format)

        let results = Task {
            for try await result in transcriber.results {
                let range = result.range
                guard range.isValid, !range.start.seconds.isNaN, !range.end.seconds.isNaN else { continue }
                onResult(result.text, range, result.isFinal)
            }
        }

        let exactRate = format.sampleRate == 16_000
        let inputs = AsyncThrowingStream<AnalyzerInput, Error> { continuation in
            let feeder = Task {
                do {
                    for await chunk in audio {
                        let buffer = try converter.convert(.make(samples: chunk.samples))
                        guard buffer.frameLength > 0 else { continue }
                        if exactRate {
                            let start = CMTime(value: CMTimeValue(chunk.startSample), timescale: 16_000)
                            continuation.yield(AnalyzerInput(buffer: buffer, bufferStartTime: start))
                        } else {
                            continuation.yield(AnalyzerInput(buffer: buffer))
                        }
                    }
                    let tail = try converter.convert(.make(samples: []), isFinal: true)
                    if tail.frameLength > 0 {
                        continuation.yield(AnalyzerInput(buffer: tail))
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in feeder.cancel() }
        }

        do {
            if let last = try await analyzer.analyzeSequence(inputs) {
                try await analyzer.finalizeAndFinish(through: last)
            } else {
                // No audio was analyzed: nothing to finalize.
                await analyzer.cancelAndFinishNow()
                do { try await results.value } catch is CancellationError {}
                return
            }
        } catch {
            await analyzer.cancelAndFinishNow()
            results.cancel()
            _ = try? await results.value
            throw error
        }
        try await results.value
    }
```

3. Extend the `TimeSpan` extension at the bottom of the file:

```swift
extension TimeSpan {
    init(_ range: CMTimeRange) {
        self.init(start: range.start.seconds, end: range.end.seconds)
    }

    /// nil for invalid or NaN ranges (Apple uses them for untimed text).
    init?(validating range: CMTimeRange) {
        guard range.isValid, !range.start.seconds.isNaN, !range.end.seconds.isNaN else { return nil }
        self.init(range)
    }
}
```

4. In `MicrophoneSource.swift`, add at the end of the file:

```swift
extension MicrophoneSource: AudioCapture {}
```

- [ ] **Step 4: Run the engine and Core tests**

Run: `xcrun swift test --package-path Packages/ZclackEngines --skip transcribesSmokeFixture`
Expected: all pass, including the 2 new tests.
Run: `xcrun swift test --package-path Packages/ZclackCore`
Expected: all pass.

- [ ] **Step 5: Regression-check the spike's Apple path on real audio**

`run` now goes through `analyze`. Check that pipelines A and B behave as in the spike on 5 owner clips. The `--limit 5` result files are scratch output.

```bash
xcrun swift run --package-path Tools/spike -c release zclack-spike run --pipeline A,B --set dictation --limit 5 --fast
```

Expected:
- Both pipelines finish with no errors.
- The printed WER for B is ≤ 4% and for A ≤ 8% on these 5 clips. The full-set spike values are B 1.33% and A 3.98%. If either is higher, compare it with the same clips' rows in the committed `docs/spike/results/{A,B}__dictation.csv` before deciding it is a regression.

Then delete the scratch results:

```bash
rm -f docs/spike/results/*__limit5*
git status --short docs/spike/results   # expected: no output
```

If a pipeline errors or WER is far above these bounds, stop and report DONE_WITH_CONCERNS with the output.

- [ ] **Step 6: Commit**

```bash
git add Packages/ZclackEngines/Sources/AppleSpeechEngine/AppleStreamingRecognizer.swift Packages/ZclackEngines/Tests/AppleSpeechEngineTests/AppleTimedResultTests.swift Packages/ZclackCore/Sources/ZclackAudio/MicrophoneSource.swift
git commit -m "feat(engines): word-timed Apple results; microphone as AudioCapture"
```

---

### Task 8: Bundle the models, verified twice

Parakeet TDT v3 and Silero VAD go into `Zclack.app/Contents/Resources/Models` (spec §3.6, ADR-004).

- **At build time**, `Tools/models/stage-models.sh`:
  - takes the owner's local model folder;
  - checks that every file is listed in the committed `Tools/models/models.sha256` with the same hash, and that no file is extra or missing;
  - copies the folder into `build/ModelsStaging/Models`.
- **XcodeGen** bundles that folder.
- **`check-privacy.sh`** checks the built app against the same manifest.

FluidAudio's offline load path reads the bundle without writing to it: `ModelHub.loadModelsOnce` only calls `createDirectory` on a folder that already exists and loads `.mlmodelc` read-only. An app-hosted test proves the models load from the bundle.

**Files:**
- Create: `Tools/models/stage-models.sh`, `Tools/models/models.sha256` (generated)
- Modify: `project.yml`, `Tools/ci/build-app.sh`, `Tools/ci/run-all.sh`, `Tools/ci/check-privacy.sh`, `Tools/ci/test-checks.sh`
- Create: `App/Sources/Dictation/ModelLocation.swift`
- Test: `App/Tests/BundledModelsTests.swift`

- [ ] **Step 1: Write `Tools/models/stage-models.sh`** and make it executable (`chmod +x`)

```bash
#!/usr/bin/env bash
# Stages the bundled speech models (Parakeet TDT 0.6B v3, Silero VAD) into
# build/ModelsStaging/Models, which project.yml copies into Zclack.app/Contents/Resources/Models.
# Every file is checked against Tools/models/models.sha256 before and after copying. Nothing is
# downloaded: the source is a local folder fetched once with the dev-only
# `zclack-spike fetch-models`.
# Usage: stage-models.sh [--write-manifest] [source-root]
#   source-root: the folder containing Models/ (default: $ZCLACK_MODELS, else
#   ~/Library/Application Support/zclack-spike). --write-manifest regenerates the manifest from
#   the source first (only when deliberately changing the bundled models; review the diff).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
MANIFEST="$ROOT/Tools/models/models.sha256"
DEST="$ROOT/build/ModelsStaging"
WRITE=0
if [[ "${1:-}" == "--write-manifest" ]]; then WRITE=1; shift; fi
SRC="${1:-${ZCLACK_MODELS:-$HOME/Library/Application Support/zclack-spike}}"
MODEL_DIRS=(Models/parakeet-tdt-0.6b-v3 Models/silero-vad)

die() { echo "stage-models.sh: $1" >&2; exit 1; }
for d in "${MODEL_DIRS[@]}"; do
  [[ -d "$SRC/$d" ]] || die "missing $SRC/$d (fetch once with: xcrun swift run --package-path Tools/spike zclack-spike fetch-models)"
done

# Regular files under the model folders, relative to $1, sorted; download caches excluded.
list_files() { (cd "$1" && find -L "${MODEL_DIRS[@]}" -type f ! -path '*/.cache/*' ! -name '.DS_Store' | LC_ALL=C sort); }
manifest_files() { awk '{print $2}' "$MANIFEST" | LC_ALL=C sort; }

# verify <root>: exactly the manifest's files, each with its recorded hash.
verify() {
  [[ "$(list_files "$1")" == "$(manifest_files)" ]] || {
    diff <(manifest_files) <(list_files "$1") >&2 || true
    die "files in $1 differ from $MANIFEST"
  }
  (cd "$1" && shasum -a 256 -c --quiet "$MANIFEST") >&2 || die "hash mismatch in $1"
}

if [[ $WRITE == 1 ]]; then
  (cd "$SRC" && list_files "$SRC" | while IFS= read -r f; do shasum -a 256 "$f"; done) >"$MANIFEST"
  echo "wrote $(wc -l <"$MANIFEST" | tr -d ' ') entries to $MANIFEST" >&2
fi
[[ -s "$MANIFEST" ]] || die "manifest missing or empty: $MANIFEST"

verify "$SRC"
for d in "${MODEL_DIRS[@]}"; do
  mkdir -p "$DEST/$d"
  rsync -aL --delete --exclude '.cache' --exclude '.DS_Store' "$SRC/$d/" "$DEST/$d/"
done
# Model files are data: no executable bits (check-privacy.sh rejects executable files).
find "$DEST/Models" -type f -exec chmod 644 {} +
find "$DEST/Models" -type d -exec chmod 755 {} +
verify "$DEST"
echo "staged $(manifest_files | wc -l | tr -d ' ') model files in $DEST/Models" >&2
```

- [ ] **Step 2: Generate the manifest from the owner's models and review it**

Run: `Tools/models/stage-models.sh --write-manifest`
Expected:
- It prints `wrote N entries to …/models.sha256` and `staged N model files in …/build/ModelsStaging/Models`.
- `head -3 Tools/models/models.sha256` shows lines like `<64 hex>  Models/parakeet-tdt-0.6b-v3/…`.
- Every path starts with `Models/parakeet-tdt-0.6b-v3/` or `Models/silero-vad/`. Check with `grep -cvE '  Models/(parakeet-tdt-0\.6b-v3|silero-vad)/' Tools/models/models.sha256`, which should print `0`.

Run `Tools/models/stage-models.sh` again without `--write-manifest`. Expected: only the `staged …` line.

- [ ] **Step 3: Bundle the folder and the test fixture in `project.yml`.** Add the following under `targets.Zclack.sources`, after the `PRIVACY.md` entry:

```yaml
      - path: build/ModelsStaging/Models
        type: folder
        buildPhase: resources
        optional: true
```

Under `targets.ZclackTests.sources`, after `- path: App/Tests`, add:

```yaml
      - path: Tests/fixtures/smoke/fox.aiff
        buildPhase: resources
```

- [ ] **Step 4: Stage before every build.** In `Tools/ci/build-app.sh`, insert this line before `xcodegen generate --quiet`:

```bash
"$ROOT/Tools/models/stage-models.sh" >&2
```

Also change its header comment to read:
`# Stages the verified models, then builds Zclack.app (Release) into build/DerivedData. Prints the .app path.`

In `Tools/ci/run-all.sh`, change the header comment to:
`# Runs every test and check. Needs the owner's local models (see Tools/models/stage-models.sh); never uses the network.`

- [ ] **Step 5: Add `App/Sources/Dictation/ModelLocation.swift`**

```swift
import FluidAudioEngine
import Foundation

/// The app's bundled models live in Contents/Resources/Models (staged by Tools/models).
enum ModelLocation {
    /// The FluidAudio model root: it contains Models/parakeet-tdt-0.6b-v3 and Models/silero-vad.
    static var root: URL { Bundle.main.resourceURL! }

    static var parakeetIsBundled: Bool {
        FileManager.default.fileExists(atPath: FluidModelPaths.parakeetDirectory(root).path)
    }
}
```

- [ ] **Step 6: Write the app-hosted test `App/Tests/BundledModelsTests.swift`**

```swift
import FluidAudioEngine
import Foundation
import Testing
import ZclackAudio
import ZclackCore
@testable import Zclack

private final class TestBundleToken {}

/// Loads the models the way the shipped app does: from its own read-only bundle, offline.
@Suite struct BundledModelsTests {
    @Test func parakeetIsBundled() {
        #expect(ModelLocation.parakeetIsBundled)
    }

    @Test func parakeetAndSileroLoadFromTheAppBundle() async throws {
        let parakeet = ParakeetSegmentRecognizer(modelRoot: ModelLocation.root)
        try await parakeet.prepare()
        let fox = try #require(Bundle(for: TestBundleToken.self).url(forResource: "fox", withExtension: "aiff"))
        let text = try await parakeet.transcribe(samples: try AudioFileLoader.loadPipelineSamples(url: fox))
        let wer = WordErrorRate.compute(reference: "The quick brown fox jumps over the lazy dog.", hypothesis: text)
        #expect(wer.rate < 0.2, "transcript: \(text)")

        let silero = SileroUtteranceDetector(modelRoot: ModelLocation.root)
        try await silero.prepare()
    }
}
```

- [ ] **Step 7: Build and run the app tests**

```bash
xcodegen generate
xcodebuild -project Zclack.xcodeproj -scheme Zclack -destination 'platform=macOS' -derivedDataPath build/DerivedData test -only-testing:ZclackTests/BundledModelsTests 2>&1 | grep -E "Test run with|✘|error:|\*\* TEST"
```

Expected: `Test run with 2 tests passed` and `** TEST SUCCEEDED **`. The first Parakeet load can take up to about 20 s while Core ML compiles the model.

Also confirm the bundle holds the models:
`ls build/DerivedData/Build/Products/Debug/Zclack.app/Contents/Resources/Models` should list `parakeet-tdt-0.6b-v3` and `silero-vad`.

- [ ] **Step 8: Add the model check to `Tools/ci/check-privacy.sh`.**
1. In the header comment's test-overrides sentence, add `ZCLACK_MODELS_MANIFEST (models.sha256)`.
2. Insert this block right before the `# Offline mode at launch:` comment:

```bash
# Bundled models: exactly the files in Tools/models/models.sha256, each with its recorded hash
# (spec §3.6). Model files are data; the nested-code check above already rejects executables.
MODELS_MANIFEST="${ZCLACK_MODELS_MANIFEST:-$ROOT/Tools/models/models.sha256}"
RES="$APP/Contents/Resources"
if [[ ! -s "$MODELS_MANIFEST" ]]; then
  fail "model manifest missing or empty: $MODELS_MANIFEST"
elif [[ ! -d "$RES/Models" ]]; then
  fail "bundled models missing: Contents/Resources/Models"
else
  expected="$(awk '{print $2}' "$MODELS_MANIFEST" | LC_ALL=C sort)"
  actual="$(cd "$RES" && find Models -type f ! -name .DS_Store | LC_ALL=C sort)"
  if [[ "$expected" != "$actual" ]]; then
    diff <(echo "$expected") <(echo "$actual") | sed 's/^/      /' || true
    fail "bundled model files differ from the manifest"
  elif (cd "$RES" && shasum -a 256 -c --quiet "$MODELS_MANIFEST") >"$WORK/models.err" 2>&1; then
    pass "bundled models match Tools/models/models.sha256 ($(echo "$expected" | wc -l | tr -d ' ') files)"
  else
    sed 's/^/      /' "$WORK/models.err"
    fail "bundled model hash mismatch"
  fi
fi
```

- [ ] **Step 9: Add self-test cases to `Tools/ci/test-checks.sh`**

1. Make app copies cheap: the app is now about 470 MB. Change the `copy_app` line to clone on APFS:

```bash
copy_app() { rm -rf "$WORK/$1.app"; cp -Rc "$APP" "$WORK/$1.app"; }
```

2. Insert this section before the `echo "--- clean inputs"` line:

```bash
echo "--- privacy: bundled models"
MODEL_FILE="$(awk 'NR==1{print $2}' "$ROOT/Tools/models/models.sha256")"
copy_app ModelTampered
printf 'x' >>"$WORK/ModelTampered.app/Contents/Resources/$MODEL_FILE"
sign --options runtime --entitlements "$WORK/base.entitlements" "$WORK/ModelTampered.app"
expect_fail "bundled model file altered" "bundled model hash mismatch" "$PRIVACY" "$WORK/ModelTampered.app"
copy_app ModelExtra
echo extra >"$WORK/ModelExtra.app/Contents/Resources/Models/extra.bin"
sign --options runtime --entitlements "$WORK/base.entitlements" "$WORK/ModelExtra.app"
expect_fail "extra file among bundled models" "bundled model files differ from the manifest" "$PRIVACY" "$WORK/ModelExtra.app"
copy_app ModelMissing
rm -rf "$WORK/ModelMissing.app/Contents/Resources/Models"
sign --options runtime --entitlements "$WORK/base.entitlements" "$WORK/ModelMissing.app"
expect_fail "bundled models removed" "bundled models missing" "$PRIVACY" "$WORK/ModelMissing.app"
printf '' >"$WORK/empty.sha256"
expect_fail "empty model manifest" "model manifest missing or empty" env ZCLACK_MODELS_MANIFEST="$WORK/empty.sha256" "$PRIVACY" "$APP"
```

3. In the `--- clean inputs` section, add after the existing clean-app line:

```bash
expect_pass "clean app's bundled models match the manifest" "bundled models match" "$PRIVACY" "$APP"
```

- [ ] **Step 10: Run everything**

Run: `Tools/ci/run-all.sh`
Expected, ending in `All checks passed.`:
- the privacy section prints `PASS  bundled models match Tools/models/models.sha256 (N files)` and `PASS  no nested code (only Contents/MacOS/Zclack)`;
- the self-test prints `PASS  caught:` for the four new cases and `PASS  passes:` for the new clean case.

- [ ] **Step 11: Commit**

```bash
git add Tools/models/stage-models.sh Tools/models/models.sha256 project.yml Tools/ci/build-app.sh Tools/ci/run-all.sh Tools/ci/check-privacy.sh Tools/ci/test-checks.sh App/Sources/Dictation/ModelLocation.swift App/Tests/BundledModelsTests.swift
git commit -m "feat(app): bundle Parakeet and Silero, verified against a committed manifest"
```

---

### Task 9: Stable local signing (keeps macOS permissions across rebuilds)

An ad-hoc signature changes on every build, so macOS forgets the microphone and Accessibility grants each time. `build-app.sh` gains an optional `ZCLACK_SIGN_IDENTITY`: a self-signed code-signing certificate in the owner's keychain. The entitlements and the privacy checks do not change.

**Files:**
- Modify: `Tools/ci/build-app.sh`, `README.md`

- [ ] **Step 1: Pass the identity through.** In `Tools/ci/build-app.sh`, after `LOG=…`, add:

```bash
# Optional stable identity (README "Stable local signing"); default is ad-hoc ("-").
SIGN_ARGS=()
if [[ -n "${ZCLACK_SIGN_IDENTITY:-}" ]]; then SIGN_ARGS=(CODE_SIGN_IDENTITY="$ZCLACK_SIGN_IDENTITY"); fi
```

Change the xcodebuild line's `… -derivedDataPath build/DerivedData build >"$LOG" 2>&1` to:

```bash
  -destination 'platform=macOS' -derivedDataPath build/DerivedData build ${SIGN_ARGS[@]+"${SIGN_ARGS[@]}"} >"$LOG" 2>&1; then
```

macOS ships bash 3.2, which treats an empty `"${SIGN_ARGS[@]}"` as unbound under `set -u`. The `${…+…}` form avoids that.

- [ ] **Step 2: Verify that the default build is unchanged**

Run: `APP="$(Tools/ci/build-app.sh)" && codesign -dv "$APP" 2>&1 | grep -E "Signature=|flags="`
Expected: `Signature=adhoc` and `flags=0x10000(runtime)`.

- [ ] **Step 3: Document it.** In `README.md`, add after the "Build and run" section:

````markdown
## Stable local signing

macOS remembers the microphone and Accessibility permissions per code signature. The default ad-hoc signature changes on every build, so macOS asks again after each rebuild. To keep the permissions, sign with a self-signed certificate:

1. Open Keychain Access and choose **Keychain Access → Certificate Assistant → Create a Certificate…**.
2. Name it `zclack Local Signing`, set Identity Type to **Self Signed Root** and Certificate Type to **Code Signing**, then click Create.
3. Build with it:

```bash
export ZCLACK_SIGN_IDENTITY="zclack Local Signing"
Tools/ci/build-app.sh
```

The certificate stays in your keychain and is never uploaded anywhere. The privacy checks pass with either signature.
````

- [ ] **Step 4: Commit**

```bash
git add Tools/ci/build-app.sh README.md
git commit -m "build: optional stable signing identity for local builds"
```

---

### Task 10: Paste inserter

Spec §3.4 and §5.2. Behavior:

- **Secure input:** never inserts while secure input is active. It checks before waiting and again just before pasting.
- **No Accessibility:** leaves the text on the clipboard and returns `.copiedOnly`.
- **Paste sequence:**
  1. Wait up to 0.5 s for the hotkey's modifiers to be released, so ⌃⌥ is not combined with ⌘V.
  2. Snapshot every clipboard item and type.
  3. Write the text, marked `org.nspasteboard.TransientType` and `AutoGeneratedType` so clipboard managers that honor the markers skip it.
  4. Post ⌘V.
  5. After 250 ms, restore the snapshot, unless something else changed the clipboard in the meantime.

**Files:**
- Create: `App/Sources/Dictation/PasteInserter.swift`
- Test: `App/Tests/PasteInserterTests.swift`

- [ ] **Step 1: Write the failing tests**

```swift
import AppKit
import Testing
import ZclackCore
@testable import Zclack

@MainActor
private final class FakeEnvironment: InsertionEnvironment {
    var isSecureInputActive = false
    var canPostEvents = true
    var pastes = 0
    var onPaste: (() -> Void)?
    func waitForModifierRelease(timeout: Duration) async {}
    func postCommandV() {
        pastes += 1
        onPaste?()
    }
}

@MainActor
@Suite struct PasteInserterTests {
    let pasteboard = NSPasteboard(name: NSPasteboard.Name("dev.zclack.tests.\(UUID().uuidString)"))
    let environment = FakeEnvironment()
    private let custom = NSPasteboard.PasteboardType("dev.zclack.tests.custom")

    private func inserter() -> PasteInserter {
        PasteInserter(pasteboard: pasteboard, environment: environment, restoreDelay: .zero)
    }

    private func putOldContents() {
        pasteboard.clearContents()
        let item = NSPasteboardItem()
        item.setString("old", forType: .string)
        item.setData(Data([1, 2, 3]), forType: custom)
        pasteboard.writeObjects([item])
    }

    @Test func pastesThenRestoresEveryPreviousType() async {
        putOldContents()
        var duringPaste: (String?, Bool)?
        environment.onPaste = {
            let transient = self.pasteboard.pasteboardItems?.first?.types.contains(.init("org.nspasteboard.TransientType")) ?? false
            duringPaste = (self.pasteboard.string(forType: .string), transient)
        }
        let outcome = await inserter().insert("new text")
        #expect(outcome == .pasted)
        #expect(environment.pastes == 1)
        #expect(duringPaste?.0 == "new text")
        #expect(duringPaste?.1 == true)
        #expect(pasteboard.string(forType: .string) == "old")
        #expect(pasteboard.data(forType: custom) == Data([1, 2, 3]))
        pasteboard.releaseGlobally()
    }

    @Test func leavesClipboardAloneIfSomethingElseChangedIt() async {
        putOldContents()
        environment.onPaste = {
            self.pasteboard.clearContents()
            self.pasteboard.setString("other", forType: .string)
        }
        _ = await inserter().insert("new text")
        #expect(pasteboard.string(forType: .string) == "other")
        pasteboard.releaseGlobally()
    }

    @Test func secureInputBlocksInsertionAndLeavesClipboardUntouched() async {
        putOldContents()
        environment.isSecureInputActive = true
        #expect(await inserter().insert("secret") == .blockedBySecureInput)
        #expect(environment.pastes == 0)
        #expect(pasteboard.string(forType: .string) == "old")
        pasteboard.releaseGlobally()
    }

    @Test func withoutAccessibilityTheTextIsLeftOnTheClipboard() async {
        putOldContents()
        environment.canPostEvents = false
        #expect(await inserter().insert("new text") == .copiedOnly)
        #expect(environment.pastes == 0)
        #expect(pasteboard.string(forType: .string) == "new text")
        pasteboard.releaseGlobally()
    }

    @Test func emptyClipboardIsRestoredAsEmpty() async {
        pasteboard.clearContents()
        _ = await inserter().insert("new text")
        #expect(pasteboard.string(forType: .string) == nil)
        pasteboard.releaseGlobally()
    }
}
```

- [ ] **Step 2: Run the tests and confirm they fail**

```bash
xcodegen generate
xcodebuild -project Zclack.xcodeproj -scheme Zclack -destination 'platform=macOS' -derivedDataPath build/DerivedData test -only-testing:ZclackTests/PasteInserterTests 2>&1 | grep -E "Test run with|✘|error:|\*\* TEST"
```

Expected: compile errors `cannot find type 'InsertionEnvironment'` and `'PasteInserter'`.

- [ ] **Step 3: Implement `App/Sources/Dictation/PasteInserter.swift`**

```swift
import AppKit
import ApplicationServices
import Carbon.HIToolbox
import ZclackCore

/// What paste insertion needs from the system; faked in tests.
@MainActor
protocol InsertionEnvironment {
    /// A password field (or similar) has turned on secure event input.
    var isSecureInputActive: Bool { get }
    /// zclack may post keyboard events (the Accessibility permission).
    var canPostEvents: Bool { get }
    /// Waits until no modifier keys are held (the hotkey's ⌃⌥), or until `timeout`.
    func waitForModifierRelease(timeout: Duration) async
    func postCommandV()
}

/// Inserts text by paste (spec §3.4, ADR-008): snapshot the clipboard, write the text marked
/// transient, send ⌘V, then put the clipboard back. Never inserts while secure input is active.
/// Without the Accessibility permission, leaves the text on the clipboard instead (spec §5.2).
@MainActor
final class PasteInserter: TextInserter {
    /// nspasteboard.org markers: clipboard managers that honor them skip this item.
    static let transientTypes: [NSPasteboard.PasteboardType] = [
        .init("org.nspasteboard.TransientType"),
        .init("org.nspasteboard.AutoGeneratedType"),
    ]

    private let pasteboard: NSPasteboard
    private let environment: any InsertionEnvironment
    private let restoreDelay: Duration

    init(
        pasteboard: NSPasteboard = .general,
        environment: any InsertionEnvironment = SystemInsertionEnvironment(),
        restoreDelay: Duration = .milliseconds(250)
    ) {
        self.pasteboard = pasteboard
        self.environment = environment
        self.restoreDelay = restoreDelay
    }

    func insert(_ text: String) async -> InsertionOutcome {
        guard !environment.isSecureInputActive else { return .blockedBySecureInput }
        guard environment.canPostEvents else {
            pasteboard.clearContents()
            pasteboard.setString(text, forType: .string)
            return .copiedOnly
        }
        await environment.waitForModifierRelease(timeout: .milliseconds(500))
        // A password field may have taken focus while we waited.
        guard !environment.isSecureInputActive else { return .blockedBySecureInput }

        let saved = PasteboardSnapshot(pasteboard)
        pasteboard.clearContents()
        let item = NSPasteboardItem()
        item.setString(text, forType: .string)
        for type in Self.transientTypes { item.setData(Data(), forType: type) }
        pasteboard.writeObjects([item])
        let ours = pasteboard.changeCount

        environment.postCommandV()
        // The target app reads the clipboard when it handles ⌘V; restoring at once could race it.
        try? await Task.sleep(for: restoreDelay)
        if pasteboard.changeCount == ours { saved.restore(to: pasteboard) }
        return .pasted
    }
}

/// Every item and type on a pasteboard, as data.
struct PasteboardSnapshot {
    private let items: [[(NSPasteboard.PasteboardType, Data)]]

    init(_ pasteboard: NSPasteboard) {
        items = (pasteboard.pasteboardItems ?? []).map { item in
            item.types.compactMap { type in item.data(forType: type).map { (type, $0) } }
        }
    }

    func restore(to pasteboard: NSPasteboard) {
        pasteboard.clearContents()
        let restored = items.map { pairs in
            let item = NSPasteboardItem()
            for (type, data) in pairs { item.setData(data, forType: type) }
            return item
        }
        if !restored.isEmpty { pasteboard.writeObjects(restored) }
    }
}

@MainActor
struct SystemInsertionEnvironment: InsertionEnvironment {
    var isSecureInputActive: Bool { IsSecureEventInputEnabled() }
    var canPostEvents: Bool { AXIsProcessTrusted() }

    func waitForModifierRelease(timeout: Duration) async {
        let held: CGEventFlags = [.maskControl, .maskAlternate, .maskCommand, .maskShift]
        let clock = ContinuousClock()
        let end = clock.now + timeout
        while clock.now < end, !CGEventSource.flagsState(.combinedSessionState).intersection(held).isEmpty {
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    /// The same events the spike's AX probe used; they pasted in TextEdit, Safari, Notes,
    /// Slack and VS Code from a sandboxed app.
    func postCommandV() {
        let source = CGEventSource(stateID: .combinedSessionState)
        let key = CGKeyCode(kVK_ANSI_V)
        for keyDown in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: keyDown)
            event?.flags = .maskCommand
            event?.post(tap: .cghidEventTap)
        }
    }
}
```

- [ ] **Step 4: Run the tests and confirm they pass**

Run the same `xcodebuild … -only-testing:ZclackTests/PasteInserterTests` command.
Expected: `Test run with 5 tests passed`.

- [ ] **Step 5: Commit**

```bash
git add App/Sources/Dictation/PasteInserter.swift App/Tests/PasteInserterTests.swift
git commit -m "feat(app): clipboard-safe paste insertion with secure-input guard"
```

---

### Task 11: Global hotkey

Carbon `RegisterEventHotKey` delivers press and release events with no Input Monitoring permission (spec §5). It works in the App Sandbox. Carbon calls the handler on the main thread.

**Files:**
- Create: `App/Sources/Dictation/HotkeyCenter.swift`
- Test: `App/Tests/HotkeyCenterTests.swift`

- [ ] **Step 1: Write the failing test**

```swift
import Carbon.HIToolbox
import Testing
@testable import Zclack

@MainActor
@Suite struct HotkeyCenterTests {
    @Test func registersAndInvalidatesAnUnusedShortcut() throws {
        let center = HotkeyCenter()
        let rare = HotkeyCenter.Shortcut(
            keyCode: UInt32(kVK_F19), modifiers: UInt32(cmdKey | controlKey | optionKey | shiftKey), display: "⌃⌥⇧⌘F19")
        try center.register(rare)
        center.invalidate()
    }

    @Test func defaultShortcutIsControlOptionSpace() {
        let shortcut = HotkeyCenter.Shortcut.defaultDictation
        #expect(shortcut.keyCode == UInt32(kVK_Space))
        #expect(shortcut.modifiers == UInt32(controlKey | optionKey))
        #expect(shortcut.display == "⌃⌥Space")
    }
}
```

- [ ] **Step 2: Run the test and confirm it fails**

Run `xcodegen generate`, then the app test command with `-only-testing:ZclackTests/HotkeyCenterTests`.
Expected: compile error `cannot find 'HotkeyCenter' in scope`.

- [ ] **Step 3: Implement `App/Sources/Dictation/HotkeyCenter.swift`**

```swift
import Carbon.HIToolbox

/// A global hotkey through Carbon `RegisterEventHotKey` (spec §5): press and release events,
/// no Input Monitoring permission, allowed in the App Sandbox. Lives for the app's lifetime;
/// call `invalidate()` to tear down.
@MainActor
final class HotkeyCenter {
    struct Shortcut: Equatable, Sendable {
        var keyCode: UInt32
        /// Carbon modifier mask (`controlKey`, `optionKey`, `cmdKey`, `shiftKey`).
        var modifiers: UInt32
        var display: String

        /// ADR-009 default.
        static let defaultDictation = Shortcut(
            keyCode: UInt32(kVK_Space), modifiers: UInt32(controlKey | optionKey), display: "⌃⌥Space")
    }

    struct RegistrationError: Error, CustomStringConvertible {
        let status: OSStatus
        var description: String { "The hotkey is unavailable (error \(status)). Another app may be using it." }
    }

    var onPress: (() -> Void)?
    var onRelease: (() -> Void)?
    private var hotKeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?
    private static let signature: OSType = 0x7A63_6C6B // 'zclk'

    func register(_ shortcut: Shortcut) throws {
        unregister()
        if handlerRef == nil {
            var types = [
                EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
                EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased)),
            ]
            let status = InstallEventHandler(
                GetApplicationEventTarget(), hotkeyEventHandler, types.count, &types,
                Unmanaged.passUnretained(self).toOpaque(), &handlerRef)
            guard status == noErr else { throw RegistrationError(status: status) }
        }
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(
            shortcut.keyCode, shortcut.modifiers, EventHotKeyID(signature: Self.signature, id: 1),
            GetApplicationEventTarget(), 0, &ref)
        guard status == noErr else { throw RegistrationError(status: status) }
        hotKeyRef = ref
    }

    func unregister() {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
            self.hotKeyRef = nil
        }
    }

    func invalidate() {
        unregister()
        if let handlerRef {
            RemoveEventHandler(handlerRef)
            self.handlerRef = nil
        }
    }

    fileprivate func handle(kind: UInt32) {
        switch Int(kind) {
        case kEventHotKeyPressed: onPress?()
        case kEventHotKeyReleased: onRelease?()
        default: break
        }
    }
}

/// Carbon calls this on the main thread.
private func hotkeyEventHandler(
    _ next: EventHandlerCallRef?, _ event: EventRef?, _ userData: UnsafeMutableRawPointer?
) -> OSStatus {
    guard let event, let userData else { return OSStatus(eventNotHandledErr) }
    let kind = GetEventKind(event)
    let center = Unmanaged<HotkeyCenter>.fromOpaque(userData).takeUnretainedValue()
    MainActor.assumeIsolated { center.handle(kind: kind) }
    return noErr
}
```

- [ ] **Step 4: Run the tests and confirm they pass**

Expected: `Test run with 2 tests passed`.

- [ ] **Step 5: Commit**

```bash
git add App/Sources/Dictation/HotkeyCenter.swift App/Tests/HotkeyCenterTests.swift
git commit -m "feat(app): global hotkey via Carbon RegisterEventHotKey"
```

---

### Task 12: Engine hub and permissions

`EngineHub` owns the three engines and handles warm-up:
- **Apple model:** checks Apple's speech-model status and prepares it when installed. It downloads only after the user agrees (PRIVACY.md).
- **Refinement:** prepares Silero and Parakeet concurrently with Apple.
- **Recognizer choice:** hands out a `DictationPipeline`. Refinement is attached only once Parakeet is ready, and the hub falls back to Apple-only when Parakeet is unavailable (spec §5.2).

`Permissions` reports and requests the microphone and Accessibility permissions.

**Files:**
- Create: `App/Sources/Dictation/EngineHub.swift`, `App/Sources/Dictation/Permissions.swift`
- Test: `App/Tests/EngineHubTests.swift`

- [ ] **Step 1: Write the failing test**

```swift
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
```

- [ ] **Step 2: Run the test and confirm it fails**

Run `xcodegen generate`, then the app test command with `-only-testing:ZclackTests/EngineHubTests`.
Expected: compile error `cannot find 'EngineHub' in scope`.

- [ ] **Step 3: Implement `App/Sources/Dictation/EngineHub.swift`**

```swift
import AppleSpeechEngine
import FluidAudioEngine
import Foundation
import Observation
import Speech
import ZclackCore

/// Owns the speech engines: warms them up at launch, asks macOS for Apple's model only after
/// the user agrees, and builds each dictation's pipeline (ADR-008 pipeline B, or pipeline A
/// while Parakeet is not ready or unavailable).
@MainActor
@Observable
final class EngineHub {
    enum SpeechModel: Equatable {
        case unknown, checking, needsDownload, downloading, unsupported, preparing, ready
        case failed(String)
    }

    enum Refinement: Equatable {
        case notStarted, preparing, ready
        case unavailable(String)
    }

    private(set) var speechModel: SpeechModel = .unknown
    private(set) var refinement: Refinement = .notStarted

    private let apple = AppleStreamingRecognizer()
    private let detector: SileroUtteranceDetector
    private let parakeet: ParakeetSegmentRecognizer

    init(modelRoot: URL = ModelLocation.root) {
        detector = SileroUtteranceDetector(modelRoot: modelRoot)
        parakeet = ParakeetSegmentRecognizer(modelRoot: modelRoot)
    }

    var canDictate: Bool { speechModel == .ready }

    /// Checks Apple's model and warms up every engine. Never downloads anything.
    func prepare() async {
        async let refine: Void = prepareRefinement()
        await prepareSpeechModel()
        await refine
    }

    /// Asks macOS to download Apple's speech model. Call only after the user agreed: macOS (not
    /// zclack) contacts Apple (PRIVACY.md).
    func downloadSpeechModel() async {
        speechModel = .downloading
        do {
            try await apple.installAssets()
            await prepareSpeechModel()
        } catch {
            speechModel = .failed("Download failed: \(error.localizedDescription)")
        }
    }

    /// The pipeline for a new dictation, or nil until Apple's model is ready.
    func makeRecognizer() -> DictationPipeline? {
        guard canDictate else { return nil }
        let stage = refinement == .ready ? DictationPipeline.Refinement(detector: detector, pass2: parakeet) : nil
        return DictationPipeline(pass1: apple, refinement: stage)
    }

    func prepareSpeechModel() async {
        speechModel = .checking
        switch await apple.assetStatus() {
        case .installed:
            speechModel = .preparing
            do {
                try await apple.prepare()
                speechModel = .ready
            } catch {
                speechModel = .failed(String(describing: error))
            }
        case .supported: speechModel = .needsDownload
        case .downloading: speechModel = .downloading
        case .unsupported: speechModel = .unsupported
        @unknown default: speechModel = .unsupported
        }
    }

    func prepareRefinement() async {
        guard refinement != .ready, refinement != .preparing else { return }
        refinement = .preparing
        do {
            try await detector.prepare()
            try await parakeet.prepare() // first launch compiles the model: about 12–20 s
            refinement = .ready
        } catch {
            refinement = .unavailable(String(describing: error))
        }
    }
}

extension EngineHub.SpeechModel {
    var setupDetail: String {
        switch self {
        case .unknown, .checking: "Checking…"
        case .needsDownload: "Not on this Mac yet. macOS downloads it from Apple once, with your OK."
        case .downloading: "macOS is downloading it…"
        case .unsupported: "This Mac does not support Apple's on-device English speech model."
        case .preparing: "Loading…"
        case .ready: "Installed. Live text comes from this model."
        case .failed(let message): "Could not load it: \(message)"
        }
    }
}

extension EngineHub.Refinement {
    var setupDetail: String {
        switch self {
        case .notStarted, .preparing: "Preparing. The first launch can take about 20 seconds."
        case .ready: "Ready. Refines each sentence for better accuracy."
        case .unavailable(let message): "Unavailable (\(message)). Dictation still works with Apple's model alone."
        }
    }
}
```

- [ ] **Step 4: Implement `App/Sources/Dictation/Permissions.swift`**

```swift
import AppKit
import ApplicationServices
import AVFoundation
import Observation
import ZclackAudio

/// Microphone and Accessibility status and requests.
@MainActor
@Observable
final class Permissions {
    enum Microphone: Equatable { case notDetermined, granted, denied }

    static let microphonePane = "Privacy_Microphone"
    static let accessibilityPane = "Privacy_Accessibility"

    private(set) var microphone: Microphone = .notDetermined
    private(set) var accessibility = false

    func refresh() {
        microphone = switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: .granted
        case .notDetermined: .notDetermined
        default: .denied
        }
        accessibility = AXIsProcessTrusted()
    }

    func requestMicrophone() async {
        _ = await MicrophoneSource.requestPermission()
        refresh()
    }

    /// Shows macOS's Accessibility prompt, which sends the user to System Settings. zclack needs
    /// it only to send ⌘V.
    func requestAccessibility() {
        // The literal value of kAXTrustedCheckOptionPrompt (a global var, not concurrency-safe in Swift 6).
        accessibility = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    func openSettings(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") {
            NSWorkspace.shared.open(url)
        }
    }
}
```

- [ ] **Step 5: Run the tests and confirm they pass**

Expected: `Test run with 2 tests passed`.

- [ ] **Step 6: Commit**

```bash
git add App/Sources/Dictation/EngineHub.swift App/Sources/Dictation/Permissions.swift App/Tests/EngineHubTests.swift
git commit -m "feat(app): engine warm-up, speech-model consent, permissions"
```

---

### Task 13: App wiring: AppModel, panel, setup window, menu

This task connects the hotkey, session, panel and inserter.

- **Panel:** a borderless non-activating `NSPanel` at the bottom center of the screen under the mouse. It never steals focus, except when it shows Copy and Dismiss after a withheld insertion.
- **Setup window:** an AppKit window hosting SwiftUI. It opens at launch when something is missing, and from the menu.
- **Launch work** (hotkey, engine warm-up) is skipped while the app hosts unit tests.
- **Order at launch:** `ZclackApp.init` must call `AppBootstrap.run()` before creating `AppModel`, which creates FluidAudio engines. `check-privacy.sh` requires `AppBootstrap.run()` as its own statement line in `ZclackApp.swift`.

**Files:**
- Create: `App/Sources/Dictation/AppModel.swift`, `App/Sources/Panel/PanelController.swift`, `App/Sources/Panel/TranscriptView.swift`, `App/Sources/Setup/SetupView.swift`
- Modify: `App/Sources/MenuContent.swift`, `App/Sources/ZclackApp.swift`
- Test: `App/Tests/AppModelTests.swift`

- [ ] **Step 1: Write the failing tests**

```swift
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
```

- [ ] **Step 2: Run the tests and confirm they fail**

Run `xcodegen generate`, then the app test command with `-only-testing:ZclackTests/AppModelTests`.
Expected: compile errors for `AppModel` and `TranscriptView`.

- [ ] **Step 3: Implement `App/Sources/Dictation/AppModel.swift`**

```swift
import AppKit
import Observation
import ZclackAudio
import ZclackCore

/// Connects the hotkey, the dictation session, the panel and the inserter.
@MainActor
@Observable
final class AppModel {
    enum PanelState: Equatable {
        case hidden
        case listening
        case finishing
        /// A short message; hides by itself.
        case notice(String)
        /// Text was not pasted: it stays in the panel with Copy and Dismiss.
        case kept(String)
    }

    static var isHostingTests: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
            || NSClassFromString("XCTestCase") != nil
    }

    let engines = EngineHub()
    let permissions = Permissions()
    let session: DictationSession
    let shortcut = HotkeyCenter.Shortcut.defaultDictation
    private(set) var panelState: PanelState = .hidden
    private(set) var hotkeyError: String?
    var hotkeyMode: HotkeyMode {
        didSet {
            gesture.mode = hotkeyMode
            defaults.set(hotkeyMode.rawValue, forKey: Self.modeKey)
        }
    }

    private let defaults: UserDefaults
    @ObservationIgnored private var gesture: HotkeyGesture
    private let hotkeys = HotkeyCenter()
    @ObservationIgnored private var panel: PanelController?
    @ObservationIgnored private var setupWindow: SetupWindowController?
    @ObservationIgnored private var hideTask: Task<Void, Never>?
    private static let modeKey = "hotkeyMode"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let mode = HotkeyMode(rawValue: defaults.string(forKey: Self.modeKey) ?? "") ?? .holdToTalk
        hotkeyMode = mode
        gesture = HotkeyGesture(mode: mode)
        session = DictationSession(capture: MicrophoneSource(), inserter: PasteInserter())
        session.onUnexpectedEnd = { [weak self] result in
            self?.present(.notice("Dictation stopped: \(result.failure ?? "unknown error")"), hideAfter: .seconds(5))
        }
    }

    /// Launch work: hotkey, permission check, engine warm-up, setup window if needed.
    func launch() {
        hotkeys.onPress = { [weak self] in self?.hotkeyPressed() }
        hotkeys.onRelease = { [weak self] in self?.hotkeyReleased() }
        do {
            try hotkeys.register(shortcut)
        } catch {
            hotkeyError = String(describing: error)
        }
        permissions.refresh()
        Task {
            await engines.prepare()
            if needsSetup { showSetup() }
        }
    }

    var isDictating: Bool { session.phase == .listening }

    var needsSetup: Bool {
        if permissions.microphone != .granted || !permissions.accessibility { return true }
        switch engines.speechModel {
        case .needsDownload, .unsupported, .failed: return true
        default: return false
        }
    }

    var statusLine: String {
        if hotkeyError != nil { return "Hotkey \(shortcut.display) unavailable" }
        switch engines.speechModel {
        case .unknown, .checking, .preparing: return "Loading speech model…"
        case .downloading: return "Downloading Apple's speech model…"
        case .needsDownload, .unsupported, .failed: return "Setup needed"
        case .ready: break
        }
        if permissions.microphone != .granted { return "Setup needed" }
        switch engines.refinement {
        case .notStarted, .preparing: return "Ready (Parakeet still loading)"
        case .unavailable: return "Ready, basic accuracy (Parakeet unavailable)"
        case .ready:
            return hotkeyMode == .holdToTalk
                ? "Ready: hold \(shortcut.display) to dictate"
                : "Ready: press \(shortcut.display) to dictate"
        }
    }

    // MARK: Actions

    func hotkeyPressed() {
        if let action = gesture.pressed(isDictating: isDictating) { perform(action) }
    }

    func hotkeyReleased() {
        if let action = gesture.released(isDictating: isDictating) { perform(action) }
    }

    func toggleFromMenu() {
        perform(isDictating ? .stop : .start)
    }

    func showSetup() {
        if setupWindow == nil { setupWindow = SetupWindowController(model: self) }
        setupWindow?.show()
    }

    func recheck() {
        permissions.refresh()
        Task { await engines.prepare() }
    }

    func copyLastText() {
        let text = session.lastResult?.text ?? session.snapshot.text
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        present(.hidden)
    }

    func dismissPanel() {
        present(.hidden)
    }

    private func perform(_ action: HotkeyGesture.Action) {
        switch action {
        case .start: startDictation()
        case .stop: Task { await stopDictation() }
        }
    }

    private func startDictation() {
        permissions.refresh()
        guard permissions.microphone == .granted else {
            showSetup()
            return
        }
        guard let recognizer = engines.makeRecognizer() else {
            switch engines.speechModel {
            case .unknown, .checking, .preparing:
                present(.notice("zclack is still loading its speech model…"), hideAfter: .seconds(3))
            default:
                present(.notice("Finish setup to start dictating."), hideAfter: .seconds(3))
                showSetup()
            }
            return
        }
        guard session.start(with: recognizer) else {
            if session.phase == .draining {
                present(.notice("Finishing the previous dictation…"), hideAfter: .seconds(2))
            } else if let failure = session.lastResult?.failure {
                present(.notice(failure), hideAfter: .seconds(4))
            }
            return
        }
        present(.listening)
    }

    private func stopDictation() async {
        guard isDictating else { return }
        panelState = .finishing
        guard let result = await session.stop() else { return }
        switch result.outcome {
        case .pasted:
            present(.hidden)
        case .copiedOnly:
            present(.kept("Copied. Press ⌘V to paste. To paste automatically, allow zclack in Accessibility settings."),
                    hideAfter: .seconds(10))
        case .blockedBySecureInput:
            present(.kept("Not inserted: a password field is active."), hideAfter: .seconds(10))
        case nil:
            if let failure = result.failure {
                present(.notice("Dictation stopped: \(failure)"), hideAfter: .seconds(4))
            } else {
                present(.hidden)
            }
        }
    }

    private func present(_ state: PanelState, hideAfter delay: Duration? = nil) {
        hideTask?.cancel()
        panelState = state
        if panel == nil { panel = PanelController(model: self) }
        guard state != .hidden else {
            panel?.hide()
            return
        }
        var interactive = false
        if case .kept = state { interactive = true }
        panel?.show(interactive: interactive)
        if let delay {
            hideTask = Task { [weak self] in
                try? await Task.sleep(for: delay)
                guard !Task.isCancelled else { return }
                self?.present(.hidden)
            }
        }
    }
}
```

- [ ] **Step 4: Implement `App/Sources/Panel/PanelController.swift`**

```swift
import AppKit
import SwiftUI

/// Borderless floating panel that never activates zclack, so the app you are typing in keeps
/// focus. It can become key only while it shows Copy and Dismiss (text was not pasted).
final class DictationPanel: NSPanel {
    var allowsKey = false
    override var canBecomeKey: Bool { allowsKey }
    override var canBecomeMain: Bool { false }

    static func make(content: NSViewController) -> DictationPanel {
        let panel = DictationPanel(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 120),
            styleMask: [.nonactivatingPanel, .borderless],
            backing: .buffered,
            defer: true
        )
        panel.contentViewController = content
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isMovableByWindowBackground = true
        panel.becomesKeyOnlyIfNeeded = true
        return panel
    }
}

@MainActor
final class PanelController {
    private let panel: DictationPanel

    init(model: AppModel) {
        let host = NSHostingController(rootView: TranscriptView(model: model))
        host.sizingOptions = [.preferredContentSize]
        panel = DictationPanel.make(content: host)
    }

    func show(interactive: Bool) {
        panel.allowsKey = interactive
        if !panel.isVisible { position() }
        panel.orderFrontRegardless()
        if interactive { panel.makeKey() }
    }

    func hide() {
        panel.allowsKey = false
        panel.orderOut(nil)
    }

    /// Bottom center of the screen under the mouse. The panel grows upward as text arrives.
    private func position() {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return }
        let size = panel.frame.size
        panel.setFrameOrigin(NSPoint(x: visible.midX - size.width / 2, y: visible.minY + 96))
    }
}
```

- [ ] **Step 5: Implement `App/Sources/Panel/TranscriptView.swift`**

```swift
import SwiftUI
import ZclackCore

/// Panel content: status line, live transcript (confirmed text in primary color, tentative text
/// in gray), and Copy / Dismiss when text was not pasted.
struct TranscriptView: View {
    let model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            let snapshot = model.session.snapshot
            if showsTranscript, !snapshot.isEmpty {
                Text(Self.attributed(snapshot))
                    .font(.title3)
                    .lineLimit(8)
                    .truncationMode(.head)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
            }
            if case .kept = model.panelState {
                HStack {
                    Spacer()
                    Button("Copy") { model.copyLastText() }
                    Button("Dismiss") { model.dismissPanel() }
                        .keyboardShortcut(.cancelAction)
                }
            }
        }
        .padding(16)
        .frame(width: 560, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var showsTranscript: Bool {
        switch model.panelState {
        case .listening, .finishing, .kept: true
        case .hidden, .notice: false
        }
    }

    @ViewBuilder private var header: some View {
        switch model.panelState {
        case .listening:
            Label("Listening", systemImage: "mic.fill").foregroundStyle(.red)
        case .finishing:
            Label("Finishing…", systemImage: "ellipsis")
        case .notice(let message), .kept(let message):
            Text(message)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        case .hidden:
            EmptyView()
        }
    }

    static func attributed(_ snapshot: TranscriptSnapshot) -> AttributedString {
        var result = AttributedString()
        for (index, run) in snapshot.runs.enumerated() {
            var piece = AttributedString((index == 0 ? "" : " ") + run.text)
            piece[AttributeScopes.SwiftUIAttributes.ForegroundColorAttribute.self] =
                run.style == .confirmed ? Color.primary : Color.secondary
            result += piece
        }
        return result
    }
}
```

- [ ] **Step 6: Implement `App/Sources/Setup/SetupView.swift`**

```swift
import AppKit
import SwiftUI

/// Hosts the setup checklist in a normal window (opened at launch when something is missing).
@MainActor
final class SetupWindowController {
    private unowned let model: AppModel
    private var window: NSWindow?

    init(model: AppModel) {
        self.model = model
    }

    func show() {
        if window == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: SetupView(model: model)))
            window.title = "Set Up zclack"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            self.window = window
        }
        NSApplication.shared.activate()
        window?.center()
        window?.makeKeyAndOrderFront(nil)
    }
}

/// First-run checklist (spec §5.2): permissions, Apple's speech model, the bundled Parakeet model.
struct SetupView: View {
    let model: AppModel
    @State private var confirmingDownload = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Set up zclack").font(.title2.bold())
            Text("zclack needs a few things before you can dictate. Speech is turned into text on this Mac; nothing is sent anywhere.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            microphoneRow
            accessibilityRow
            speechModelRow
            SetupRow(title: "Parakeet model (included)", detail: model.engines.refinement.setupDetail,
                     done: model.engines.refinement == .ready) { EmptyView() }
            HStack {
                Spacer()
                Button("Check Again") { model.recheck() }
            }
        }
        .padding(24)
        .frame(width: 520)
        .task {
            // macOS sends no notification when Accessibility is granted, so poll while open.
            while !Task.isCancelled {
                model.permissions.refresh()
                try? await Task.sleep(for: .seconds(1))
            }
        }
        .confirmationDialog("Download Apple's speech model?", isPresented: $confirmingDownload) {
            Button("Download") { Task { await model.engines.downloadSpeechModel() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("macOS will download Apple's English speech model from Apple, once, and keep it for zclack. zclack itself never connects to the internet. After this, dictation works offline.")
        }
    }

    private var microphoneRow: some View {
        SetupRow(title: "Microphone", detail: "zclack listens only while you dictate.",
                 done: model.permissions.microphone == .granted) {
            switch model.permissions.microphone {
            case .notDetermined:
                Button("Allow…") { Task { await model.permissions.requestMicrophone() } }
            case .denied:
                Button("Open System Settings") { model.permissions.openSettings(Permissions.microphonePane) }
            case .granted:
                EmptyView()
            }
        }
    }

    private var accessibilityRow: some View {
        SetupRow(title: "Paste into apps (Accessibility)",
                 detail: "Lets zclack paste the text into the app you are using. Without it, zclack copies the text and you press ⌘V.",
                 done: model.permissions.accessibility) {
            HStack {
                Button("Allow…") { model.permissions.requestAccessibility() }
                Button("Open System Settings") { model.permissions.openSettings(Permissions.accessibilityPane) }
            }
        }
    }

    private var speechModelRow: some View {
        let state = model.engines.speechModel
        return SetupRow(title: "Apple speech model", detail: state.setupDetail, done: state == .ready) {
            if state == .needsDownload {
                Button("Download…") { confirmingDownload = true }
            } else if case .failed = state {
                Button("Try Again") { model.recheck() }
            }
        }
    }
}

private struct SetupRow<Actions: View>: View {
    let title: String
    let detail: String
    let done: Bool
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: done ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(done ? Color.green : Color.secondary)
                .font(.title3)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            if !done { actions() }
        }
    }
}
```

- [ ] **Step 7: Replace `App/Sources/MenuContent.swift`**

```swift
import SwiftUI
import ZclackCore

struct MenuContent: View {
    let model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Text(model.statusLine)
        Button(model.isDictating ? "Stop Dictation" : "Start Dictation (\(model.shortcut.display))") {
            model.toggleFromMenu()
        }
        .disabled(!model.isDictating && !model.engines.canDictate)
        Picker("Hotkey", selection: Bindable(model).hotkeyMode) {
            Text("Hold to Talk").tag(HotkeyMode.holdToTalk)
            Text("Press to Toggle").tag(HotkeyMode.toggle)
        }
        if let error = model.hotkeyError {
            Text(error)
        }
        Divider()
        Button("Setup…") { model.showSetup() }
        Button("Privacy…") { show(WindowID.privacy) }
        Button("Acknowledgements…") { show(WindowID.acknowledgements) }
        Divider()
        Button("Quit zclack") { NSApplication.shared.terminate(nil) }
            .keyboardShortcut("q")
    }

    /// A menu-bar-only app must activate itself, or the window opens behind other apps.
    private func show(_ id: String) {
        NSApplication.shared.activate()
        openWindow(id: id)
    }
}
```

- [ ] **Step 8: Update `App/Sources/ZclackApp.swift`.** Keep `AppBootstrap.run()` first and on its own line.

```swift
import SwiftUI

enum WindowID {
    static let acknowledgements = "acknowledgements"
    static let privacy = "privacy"
}

@main
struct ZclackApp: App {
    @State private var model: AppModel

    init() {
        AppBootstrap.run()
        // Created after AppBootstrap.run(): AppModel creates the FluidAudio engines (ADR-007).
        let model = AppModel()
        _model = State(initialValue: model)
        if !AppModel.isHostingTests { model.launch() }
    }

    var body: some Scene {
        MenuBarExtra("zclack", systemImage: model.isDictating ? "waveform.circle.fill" : "waveform") {
            MenuContent(model: model)
        }
        Window("Acknowledgements", id: WindowID.acknowledgements) {
            DocumentWindowView(document: .licenses)
        }
        Window("Privacy", id: WindowID.privacy) {
            DocumentWindowView(document: .privacy)
        }
    }
}
```

- [ ] **Step 9: Run all app tests, then everything**

Run `xcodegen generate`, then the app test command **without** `-only-testing`.
Expected: all app tests pass (4 old + 2 + 5 + 2 + 2 + 3 = 18), `** TEST SUCCEEDED **`.
Run: `Tools/ci/run-all.sh`
Expected: `All checks passed.` The privacy check still prints `PASS  ZclackApp calls AppBootstrap.run() at launch`.

- [ ] **Step 10: Smoke-launch the Release app**

```bash
APP="$(Tools/ci/build-app.sh)"; open "$APP"; sleep 5; pgrep -x Zclack && echo running
```

Expected: `running`, and the setup window appears (permissions are not granted to a fresh signature). Quit it with `osascript -e 'quit app "Zclack"'` or from its menu. Report what appeared; the owner does the full check in Task 15.

- [ ] **Step 11: Commit**

```bash
git add App/Sources/Dictation/AppModel.swift App/Sources/Panel App/Sources/Setup App/Sources/MenuContent.swift App/Sources/ZclackApp.swift App/Tests/AppModelTests.swift
git commit -m "feat(app): hotkey dictation with live panel, setup window and menu status"
```

---

### Task 14: Docs and ADR-009

**Files:**
- Modify: `PRIVACY.md`, `README.md`, `THIRD_PARTY_LICENSES.md`, `DECISIONS.md`, `docs/records/specs/2026-11-29-app-design.md`

- [ ] **Step 1: Append ADR-009 to `DECISIONS.md`**

```markdown
## ADR-009: Dictation core slice
- **Date:** 2026-11-30
- **Status:** Accepted (owner, 2026-11-30)
- **Context:** First in-app dictation, built on ADR-008 pipeline B. The owner chose a core slice: hotkey, live panel, Apple + Parakeet, paste on stop, first-run setup, bundled models, fallback to Apple-only. Text cleanup (pass 3), history, model import, a settings window and a configurable hotkey get later plans.
- **Decision:**
  - **Hotkey:** ⌃⌥Space through Carbon `RegisterEventHotKey`. Hold to talk is the default; press-to-toggle is selectable in the menu.
  - **Merge (spec §4.2):** word level. Apple's attributed runs time each pass-1 word. A pass-2 segment replaces the pass-1 words whose midpoint lies in the audio pass 2 heard (the padded cut). Segment audio never overlaps, so an exact repeat at a seam is usually a real repeat ("No. No."). Up to 3 repeated tokens are dropped only where two segments' audio touches (a forced cut, or utterances less than 2 × 0.2 s padding apart, where a word can straddle the boundary) and the left segment does not end a sentence. A late silence end that falls at or before a forced cut closes the utterance without sending silence to pass 2. After the stop deadline, the pipeline run is cancelled.
  - **Force-cut:** an utterance open for 20 s is cut at the quietest 20 ms frame in its last 5 s.
  - **Stop:** zclack waits at most 1.5 s for the pipeline; unconfirmed audio keeps its pass-1 text. A new dictation cannot start until the previous pipeline run has ended, because the engines are shared.
  - **Failures:** a failed pass-2 segment, or a failed detector, keeps pass-1 text and never stops pass 1. If pass 1 fails while listening, the dictation ends and nothing is inserted.
  - **Inserted text:** the merged text as is, since Apple and Parakeet already output casing and punctuation. Pass 3 comes later.
  - **Paste details:**
    - The clipboard item is marked `org.nspasteboard.TransientType` and `AutoGeneratedType`.
    - The previous clipboard is restored after 250 ms unless something else changed it.
    - zclack waits up to 0.5 s for the hotkey's modifiers to be released, then re-checks secure input just before pasting.
    - Without Accessibility, the text is left on the clipboard. With secure input active, nothing is inserted and the text stays in the panel.
  - **Models:**
    - Parakeet TDT v3 and Silero VAD are copied into `Contents/Resources/Models` at build time by `Tools/models/stage-models.sh`, which checks every file against the committed `Tools/models/models.sha256`.
    - `check-privacy.sh` checks the built app against the same manifest.
    - The app loads the models read-only from its bundle and never fetches them.
  - **Warm-up:** engines warm up at launch. Dictation is available once Apple's model is ready. Parakeet joins each new dictation once it is ready (the first launch compiles it, about 12–20 s).
  - **Signing:** local builds may sign with a stable self-signed identity (`ZCLACK_SIGN_IDENTITY`) so macOS keeps the microphone and Accessibility grants across rebuilds.
- **Consequences:**
  - The app grows by about 470 MB. Building it needs the owner's local model folder.
  - The privacy check now also covers model integrity.
  - Pressing the hotkey can lose about 0.1–0.2 s of audio before the microphone starts, because the mic is never kept open between dictations.
```

- [ ] **Step 2: Update `THIRD_PARTY_LICENSES.md`.** In the Parakeet and Silero rows, replace `Planned: bundled model (ADR-004, ADR-008)` with `Yes: bundled in Contents/Resources/Models (ADR-004, ADR-009)`. Do not change any other cell.

- [ ] **Step 3: Rewrite `PRIVACY.md`.** Keep every promise and check that exists today; drop *(planned)* for what is now built:

```markdown
# Privacy

zclack turns your speech into text on your Mac. Privacy is the point of the app, not a setting.

**Current status (early development):** dictation works. Hold ⌃⌥Space, speak, and release to insert the text into the app you are using. History and model import do not exist yet; items marked *(planned)* describe them. This document is updated as each feature is built.

## What zclack promises

- **Your audio and text never leave your Mac.** Speech recognition runs entirely on this computer.
- **zclack cannot connect to the internet.** It runs in Apple's App Sandbox without the network permission, so macOS blocks every network connection zclack itself makes. zclack's own code never downloads, uploads, or checks for updates: the model downloader zclack's developers use lives only in the developer tools, and the app you run contains no download routine of zclack's own. One library zclack uses (FluidAudio) contains its own model downloader. zclack switches it off at launch, and the sandbox would block it anyway.
- **No tracking.** No analytics, telemetry, crash-reporting services, or advertising identifiers.
- **Models stay local.** zclack never fetches models itself. The Parakeet speech model and the Silero voice-activity model ship inside the app, and the project's privacy check confirms the bundled files match a published list of fingerprints (`Tools/models/models.sha256`). *(planned)* Models you import will be copied into the app's own folder and checked against known fingerprints.
- **Apple's speech model is downloaded by macOS, and only if you agree.** zclack uses Apple's on-device speech recognizer. If macOS doesn't have the English model yet, zclack's setup window asks first. macOS (not zclack) then downloads it from Apple once and keeps it for zclack's use. After that, everything works offline.
- **History is off by default.** *(planned)* When the history feature arrives, transcripts (and, separately, audio) will be saved only if you turn it on. They will stay on this Mac, excluded from backups and sync, and you will be able to delete one entry or everything.

## What zclack does while you dictate

1. Audio from your microphone is held in memory only while you are dictating. macOS shows its microphone indicator during that time.
2. Apple's on-device recognizer shows live text in a small panel. The Parakeet model then refines each sentence.
3. When you finish, the final text is placed on the clipboard, marked as temporary so clipboard managers that honor the marker skip it, and pasted into the app you are typing in. Your previous clipboard contents are put back right afterward.
4. If a password field is active (macOS secure input), zclack never pastes. The text stays in the panel for you to copy or dismiss.
5. The audio is discarded. Your audio and text are never written to disk.

## Permissions

- **Microphone:** to hear you while you dictate. zclack's setup window asks for it.
- **Accessibility:** to paste the text into the app you are using (zclack sends ⌘V). Without it, zclack copies the text and you press ⌘V yourself.

## Check it yourself

- See the app's permissions (entitlements). The only ones should be `com.apple.security.app-sandbox` and `com.apple.security.device.audio-input`:
  `codesign -d --entitlements - /Applications/Zclack.app`
- Run the project's own privacy checks from a copy of the source code: `Tools/ci/check-privacy.sh /Applications/Zclack.app`. With no path, it builds the app from source and checks that build. Some checks look at how the app is built, so they also need a source build in that copy (`Tools/ci/build-app.sh`). The checks include comparing every bundled model file with `Tools/models/models.sha256`.
- Watch network activity with any network monitor. zclack opens no connections.

Third-party code and models used by zclack, and their licenses, are listed in the app under **Acknowledgements** and in `THIRD_PARTY_LICENSES.md`.
```

- [ ] **Step 4: Update `README.md`.**
1. Replace the `Status:` line with: `Status: early development. Dictation works (hotkey, live panel, Apple + Parakeet, paste). Text cleanup, history and model import are next.`
2. Replace the "Build and run" section with:

````markdown
## Build and run

The app bundles the Parakeet and Silero models, so a build needs them on disk once. The fetch is a dev-only step that uses the network; the app itself never does.

```bash
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
xcrun swift run --package-path Tools/spike zclack-spike fetch-models   # once
Tools/ci/build-app.sh                                                  # checks models against Tools/models/models.sha256, builds Release
open build/DerivedData/Build/Products/Release/Zclack.app
```

For Xcode: run `Tools/models/stage-models.sh` once, then `xcodegen generate` and `open Zclack.xcodeproj`.

## Using zclack

1. On first launch the setup window asks for the microphone and Accessibility permissions, and for your OK before macOS downloads Apple's speech model.
2. Hold ⌃⌥Space and speak. Live text appears in a panel at the bottom of the screen and is refined as you pause.
3. Release to paste the text into the app you were typing in. The menu-bar icon switches between hold-to-talk and press-to-toggle.
````

3. In "Test and verify", add the bundled-model comparison to the privacy-checks bullet.

- [ ] **Step 5: Update the spec.**
- Status line: `Status: Approved design; spike complete (ADR-008); dictation core slice built (ADR-009)`.
- §5, after the global hotkey bullet: add `Default ⌃⌥Space, hold to talk (ADR-009); configurable later.`
- §3.6 first bullet: change to `One default model bundled in Resources/Models (Parakeet TDT v3 + Silero VAD), staged at build time from a local folder and verified against Tools/models/models.sha256 (ADR-009).`
- §6.3: add the bullet `The app's bundled model files are exactly those in Tools/models/models.sha256, each with its recorded SHA-256.`

- [ ] **Step 6: Verify and commit**

Run: `Tools/ci/run-all.sh`. Expected: `All checks passed.` The license check reads the register; the bundled-document test still finds `Parakeet TDT 0.6B v3` and `CC BY 4.0`.

```bash
git add PRIVACY.md README.md THIRD_PARTY_LICENSES.md DECISIONS.md docs/records/specs/2026-11-29-app-design.md
git commit -m "docs: dictation core slice (ADR-009), privacy and README updates"
```

---

### Task 15: Owner end-to-end check

This task is run by the owner. The controller gives the owner these steps, collects the results, and records them in `docs/records/checks/2026-11-30-dictation.md`. An agent cannot press the hotkey or speak.

- [ ] **Step 1: The controller builds and launches.** The owner should have done Task 9's certificate step first, so permissions survive rebuilds.

```bash
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
export ZCLACK_SIGN_IDENTITY="zclack Local Signing"
open "$(Tools/ci/build-app.sh)"
```

- [ ] **Step 2: The owner runs the checklist and reports each result**

| # | Check | Expected |
|---|---|---|
| 1 | First launch | The setup window appears. Allow the microphone and Accessibility. If asked, download Apple's model. All four rows show green ticks (Parakeet may take about 20 s). |
| 2 | Menu | Status reads `Ready: hold ⌃⌥Space to dictate`. |
| 3 | TextEdit | Hold ⌃⌥Space and say a sentence with a pause. Gray text turns primary color after the pause. Release: the text is pasted at the cursor and the panel disappears. |
| 4 | Safari text field, Notes, Slack, VS Code | Same result in each. |
| 5 | Clipboard restore | Copy a word, dictate into TextEdit, then press ⌘V: the copied word is pasted, not the dictation. |
| 6 | Toggle mode | Menu → Hotkey → Press to Toggle. Press once to start and once to stop; the text is inserted on the second press. Switch back to hold. |
| 7 | Secure input | In Terminal, enable **Terminal → Secure Keyboard Entry**, then dictate. The panel says "Not inserted: a password field is active." Copy works. Turn Secure Keyboard Entry off afterward. |
| 8 | Without Accessibility | Turn zclack off in System Settings → Privacy & Security → Accessibility, then dictate into TextEdit. The panel says "Copied. Press ⌘V…", and ⌘V pastes the text. Turn zclack back on. |
| 9 | Offline | Turn Wi-Fi off and dictate into TextEdit. It works the same as before. Turn Wi-Fi back on. |
| 10 | Long dictation | In toggle mode, talk for over 30 s with normal pauses. The text keeps refining, and the full text is inserted on stop. |

- [ ] **Step 3: The controller records the results.** Write `docs/records/checks/2026-11-30-dictation.md`: the table with each row's result (pass/fail + note), the date, the macOS version (`sw_vers -productVersion`), and the commit (`git rev-parse --short HEAD`). Then:

```bash
git add docs/records/checks/2026-11-30-dictation.md
git commit -m "docs: owner end-to-end dictation check"
```

Any failed row becomes a fix task (with a test where possible) before the branch is offered for merge.

---

## Self-review against the spec

| Spec item | Where |
|---|---|
| §3.2 `AudioSource`, `StreamingRecognizer`, `SegmentRecognizer`, `UtteranceDetector`, `Inserter` | `AudioCapture`, `TimedStreamingRecognizer`, existing protocols, `TextInserter` (Tasks 4, 6) |
| §3.2 `TranscriptStore` (snapshots to UI) | `TranscriptMerger` + `DictationSession.snapshot` (Tasks 2, 6) |
| §3.2 `TextCleaner` (pass 3) | Out of scope (owner decision); inserted text is the merged text (ADR-009) |
| §3.3 pass 2 never stalls pass 1; 1.5 s stop wait; pass-1 fallback | Tasks 4, 6 |
| §3.3 pass 3 800 ms budget | Out of scope with pass 3 |
| §3.4 paste only, clipboard restore, secure input never inserts | Task 10 |
| §3.5 sandbox, entitlements unchanged, offline at launch before engines | Tasks 8, 13 (`AppBootstrap.run()` before `AppModel`) |
| §3.6 bundled model; import + SHA-256 manifest for imports | Bundled + manifest: Task 8; import: out of scope |
| §3.6 Apple assets only with consent | Tasks 12, 13 (confirmation dialog) |
| §4 data flow, 200 ms padding | Tasks 3, 4 (existing `SegmentCutter` padding 0.2) |
| §4.1 segment states and best-available text | Tasks 2, 4, 6 |
| §4.2 midpoint assignment, seam dedup, 20 s force-cut, out-of-order | Tasks 2, 3 |
| §5 MenuBarExtra start/stop, non-activating panel, Carbon hotkey, push-to-talk/toggle | Tasks 5, 11, 13 |
| §5 settings window, history | Out of scope (owner decision) |
| §5.2 mic denied, assets missing, model missing → fallback, Accessibility denied → clipboard, secure input, timeouts | Tasks 6, 10, 12, 13 |
| §6.2 merge, state machine, timeouts tests | Tasks 2, 3, 4, 6 |
| §6.3 privacy checks keep passing; new model check + self-test | Task 8 |
| Spike risk: Parakeet first-load compile | Task 12 warm-up at launch, status in the menu and setup window |
| Spike risk: Apple assets per app identity, reserve | Task 12 (`installAssets` reserves) |
