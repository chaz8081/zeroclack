# zclack Spike / Evaluation Harness Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build a CLI harness that runs three candidate dictation pipelines (A: Apple-only, B: Apple + Parakeet, C: WhisperKit + LocalAgreement) on the same recorded fixtures and live mic, measures latency / WER / resources / model size, probes Accessibility insertion under App Sandbox, and produces `docs/spike/report.md` with a stack recommendation.

**Architecture:** Pipeline logic lives in `Packages/ZclackCore` (pure Swift, zero third-party deps, Swift 6 mode, test-first). Audio I/O helpers live in the `ZclackAudio` target of the same package (Apple frameworks only). Each engine is its own target in `Packages/ZclackEngines` so dropping one removes its dependency. `Tools/spike` is a SwiftPM executable that wires engines into pipelines, replays fixtures in real time, and writes results. `Tools/axprobe` is a tiny app bundle used to test AX/paste insertion sandboxed vs not.

**Tech Stack:** Swift 6.4 (Xcode 27.2), macOS 26+, Swift Testing, Speech (`SpeechAnalyzer`/`SpeechTranscriber`), AVFoundation, FluidAudio 0.18.5 (Apache-2.0; Parakeet TDT v3 CC-BY-4.0, Silero VAD), WhisperKit from `argmax-oss-swift` 1.1.1 (MIT).

Spec: `docs/superpowers/specs/2026-11-29-zclack-design.md`

---

## Conventions (read before any task)

- Run every command from the repo root (`/Users/chaz80hd/github.com/chaz8081/zeroclack`) unless a step says otherwise.
- Xcode is installed but not selected. Prefix every Swift command with the developer dir, or export it once per shell:
  ```bash
  export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
  ```
- **`swift` on PATH is swiftly's 6.1.2 (`~/.swiftly/bin/swift`) and shadows Xcode.** Every `swift …` command in this plan must be run as `xcrun swift …` with `DEVELOPER_DIR` set, e.g. `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun swift test --package-path Packages/ZclackCore`. Plain `swift` fails with "using Swift tools version 6.2.0 but the installed version is 6.1.2".
- Tests use Swift Testing (`import Testing`, `@Test`, `#expect`). Run with `swift test --package-path <pkg>`.
- Integration tests that need models or Apple speech assets are gated on `ZCLACK_INTEGRATION=1` and are skipped otherwise.
- Never add a dependency without recording it in `THIRD_PARTY_LICENSES.md` in the same commit.
- Commit after every task with a Conventional Commit message. Never commit audio you did not get owner consent for (Task 14).

## File map

```
Packages/ZclackCore/
  Package.swift
  Sources/ZclackCore/
    Models.swift            AudioChunk, TimeSpan, TimedWord, RecognitionEvent, UtteranceBoundary
    Protocols.swift         StreamingRecognizer, SegmentRecognizer, UtteranceDetector
    TextNormalizer.swift    WER normalization
    WordErrorRate.swift     WERResult, WordErrorRate
    LocalAgreement.swift    LocalAgreement-2 commit policy
    Segmentation.swift      SampleBuffer, SegmentJob, SegmentCutter
    Metrics.swift           TimedEvent, EventRecorder, LatencyCalculator, Stats, Transcript
    TwoPassPipeline.swift   pass1 + VAD + pass2 orchestration
  Sources/ZclackAudio/
    AudioFormats.swift      pipeline format, buffer helpers, errors
    PCMConverter.swift      AVAudioConverter wrapper
    AudioFileLoader.swift   file -> 16 kHz mono, WAV writer
    MicrophoneSource.swift  AVAudioEngine mic -> AsyncStream<AudioChunk>
  Tests/ZclackCoreTests/    one test file per source file
  Tests/ZclackAudioTests/AudioIOTests.swift
Packages/ZclackEngines/
  Package.swift
  Sources/AppleSpeechEngine/AppleStreamingRecognizer.swift
  Sources/FluidAudioEngine/{ParakeetSegmentRecognizer,SileroUtteranceDetector,SpeechOnsetDetector,FluidModelFetcher}.swift
  Sources/WhisperKitEngine/{WhisperLocalAgreementRecognizer,WhisperModelFetcher}.swift
  Tests/{AppleSpeechEngineTests,FluidAudioEngineTests,WhisperKitEngineTests}/
Tools/spike/
  Package.swift, Info.plist
  Sources/zclack-spike/{main,Paths,ModelManifest,Pipelines,Fixtures,Replay,ResourceSampler,ProcessWatcher,Results,Report,Record,Live,Setup}.swift
  scripts/{fetch-librispeech.sh,make_librispeech_manifest.py}
Tools/axprobe/
  Package.swift, Sources/axprobe/main.swift, sandboxed.entitlements, unsandboxed.entitlements, build-app.sh
Tests/fixtures/
  smoke/fox.aiff
  dictation/{prompts.json,manifest.json,*.wav}
  librispeech/ (gitignored)
docs/spike/report.md, docs/spike/results/*.json|*.csv
```

---

### Task 0: Toolchain check

**Files:** none

- [ ] **Step 1: Verify Swift toolchain**

Run: `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift --version`
Expected: output contains `Apple Swift version 6.4`.

- [ ] **Step 2: Verify SDK**

Run: `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun --show-sdk-version`
Expected: `27.2` (or newer).

---

### Task 1: ZclackCore package, core models, protocols

**Files:**
- Create: `Packages/ZclackCore/Package.swift`
- Create: `Packages/ZclackCore/Sources/ZclackCore/Models.swift`
- Create: `Packages/ZclackCore/Sources/ZclackCore/Protocols.swift`
- Test: `Packages/ZclackCore/Tests/ZclackCoreTests/ModelsTests.swift`

- [ ] **Step 1: Create the package manifest**

`Packages/ZclackCore/Package.swift`:
```swift
// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "ZclackCore",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "ZclackCore", targets: ["ZclackCore"]),
    ],
    targets: [
        .target(name: "ZclackCore"),
        .testTarget(name: "ZclackCoreTests", dependencies: ["ZclackCore"]),
    ]
)
```

- [ ] **Step 2: Write the failing test**

`Packages/ZclackCore/Tests/ZclackCoreTests/ModelsTests.swift`:
```swift
import Testing
@testable import ZclackCore

@Test func audioChunkTimesDeriveFromSampleIndex() {
    let chunk = AudioChunk(samples: Array(repeating: 0, count: 1600), startSample: 16_000)
    #expect(chunk.startTime == 1.0)
    #expect(chunk.endTime == 1.1)
}

@Test func splitProducesContiguousChunks() {
    let chunks = AudioChunk.split(Array(repeating: 0, count: 4000), chunkSize: 1600)
    #expect(chunks.map(\.startSample) == [0, 1600, 3200])
    #expect(chunks.map(\.samples.count) == [1600, 1600, 800])
}

@Test func asyncStreamOfYieldsAllChunks() async {
    let chunks = AudioChunk.split(Array(repeating: 0, count: 3200), chunkSize: 1600)
    var seen: [Int] = []
    for await chunk in AsyncStream.of(chunks) { seen.append(chunk.startSample) }
    #expect(seen == [0, 1600])
}

@Test func confirmedDowngradesToHypothesis() {
    let event = RecognitionEvent.confirmed(text: "hi", span: TimeSpan(start: 0, end: 1.5))
    #expect(event.asHypothesis == .hypothesis(text: "hi", audioEnd: 1.5))
    #expect(event.text == "hi")
}

@Test func joinedTextUsesSingleSpaces() {
    let words = [TimedWord(text: "hello", span: TimeSpan(start: 0, end: 1)),
                 TimedWord(text: "world", span: TimeSpan(start: 1, end: 2))]
    #expect(words.joinedText == "hello world")
}
```

- [ ] **Step 3: Run test to verify it fails**

Run: `swift test --package-path Packages/ZclackCore`
Expected: build FAILS with `cannot find 'AudioChunk' in scope`.

- [ ] **Step 4: Write the models**

`Packages/ZclackCore/Sources/ZclackCore/Models.swift`:
```swift
import Foundation

/// 16 kHz mono Float32 PCM samples with their position in the session.
public struct AudioChunk: Sendable, Equatable {
    public static let sampleRate = 16_000

    public let samples: [Float]
    /// Index of `samples[0]` within the session, in samples.
    public let startSample: Int

    public init(samples: [Float], startSample: Int) {
        self.samples = samples
        self.startSample = startSample
    }

    public var startTime: TimeInterval { Double(startSample) / Double(Self.sampleRate) }
    public var endTime: TimeInterval { Double(startSample + samples.count) / Double(Self.sampleRate) }

    /// Splits a contiguous sample array into chunks (default 100 ms).
    public static func split(_ samples: [Float], chunkSize: Int = 1600, startSample: Int = 0) -> [AudioChunk] {
        stride(from: 0, to: samples.count, by: chunkSize).map { index in
            AudioChunk(
                samples: Array(samples[index..<min(index + chunkSize, samples.count)]),
                startSample: startSample + index
            )
        }
    }
}

extension AsyncStream where Element == AudioChunk {
    /// A finite stream that yields the given chunks immediately (no real-time pacing).
    public static func of(_ chunks: [AudioChunk]) -> AsyncStream<AudioChunk> {
        AsyncStream { continuation in
            for chunk in chunks { continuation.yield(chunk) }
            continuation.finish()
        }
    }
}

public struct TimeSpan: Sendable, Equatable, Hashable, Codable {
    public var start: TimeInterval
    public var end: TimeInterval

    public init(start: TimeInterval, end: TimeInterval) {
        self.start = start
        self.end = end
    }

    public var duration: TimeInterval { end - start }
}

public struct TimedWord: Sendable, Equatable {
    public var text: String
    public var span: TimeSpan

    public init(text: String, span: TimeSpan) {
        self.text = text
        self.span = span
    }
}

extension Array where Element == TimedWord {
    public var joinedText: String { map(\.text).joined(separator: " ") }
}

public enum RecognitionEvent: Sendable, Equatable {
    /// Unstable text that may still change (rendered gray in the UI).
    case hypothesis(text: String, audioEnd: TimeInterval)
    /// Text that will not change again for the given audio span.
    case confirmed(text: String, span: TimeSpan)

    public var text: String {
        switch self {
        case .hypothesis(let text, _), .confirmed(let text, _): text
        }
    }

    /// Downgrades confirmed text to a hypothesis (used when a later pass will revise it).
    public var asHypothesis: RecognitionEvent {
        switch self {
        case .hypothesis: self
        case .confirmed(let text, let span): .hypothesis(text: text, audioEnd: span.end)
        }
    }
}

public enum UtteranceBoundary: Sendable, Equatable {
    case speechStart(TimeInterval)
    case speechEnd(TimeInterval)
}
```

- [ ] **Step 5: Write the protocols**

`Packages/ZclackCore/Sources/ZclackCore/Protocols.swift`:
```swift
import Foundation

/// Pass 1: consumes live audio and emits hypothesis/confirmed text.
public protocol StreamingRecognizer: Sendable {
    /// Loads models. Must not touch the network.
    func prepare() async throws
    /// Runs until `audio` finishes and all results are final.
    func run(audio: AsyncStream<AudioChunk>, emit: @escaping @Sendable (RecognitionEvent) -> Void) async throws
}

/// Pass 2: transcribes one closed utterance with a stronger model.
public protocol SegmentRecognizer: Sendable {
    func prepare() async throws
    func transcribe(samples: [Float]) async throws -> String
}

/// Voice activity / end-of-utterance detection.
public protocol UtteranceDetector: Sendable {
    func prepare() async throws
    func process(_ chunk: AudioChunk) async throws -> [UtteranceBoundary]
    /// Called once after the last chunk; closes any open utterance.
    func flush() async -> [UtteranceBoundary]
}
```

- [ ] **Step 6: Run tests to verify they pass**

Run: `swift test --package-path Packages/ZclackCore`
Expected: `Test run with 5 tests passed`.

- [ ] **Step 7: Commit**

```bash
git add Packages/ZclackCore
git commit -m "feat(core): add ZclackCore package with audio and recognition models"
```

---

### Task 2: TextNormalizer

**Files:**
- Create: `Packages/ZclackCore/Sources/ZclackCore/TextNormalizer.swift`
- Test: `Packages/ZclackCore/Tests/ZclackCoreTests/TextNormalizerTests.swift`

- [ ] **Step 1: Write the failing test**

```swift
import Testing
@testable import ZclackCore

@Test(arguments: [
    ("Hello, World!", ["hello", "world"]),
    ("It\u{2019}s 23% done.", ["it's", "twenty", "three", "percent", "done"]),
    ("state-of-the-art", ["state", "of", "the", "art"]),
    ("1,000 apples", ["one", "thousand", "apples"]),
    ("Rock & roll", ["rock", "and", "roll"]),
    ("pi is 3.14", ["pi", "is", "three", "point", "fourteen"]),
    ("'quoted'", ["quoted"]),
    ("   ", []),
])
func normalizesForWER(input: String, expected: [String]) {
    #expect(TextNormalizer.words(input) == expected)
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `swift test --package-path Packages/ZclackCore --filter normalizesForWER`
Expected: FAIL, `cannot find 'TextNormalizer' in scope`.

- [ ] **Step 3: Implement**

`Packages/ZclackCore/Sources/ZclackCore/TextNormalizer.swift`:
```swift
import Foundation

/// Normalizes text for word error rate: lowercase, no punctuation, numbers spelled out.
/// Applied identically to references and hypotheses, so formatting differences are not errors.
public enum TextNormalizer {
    public static func words(_ text: String) -> [String] {
        var s = text.lowercased()
        s = s.replacingOccurrences(of: "\u{2019}", with: "'")
        s = s.replacingOccurrences(of: "%", with: " percent ")
        s = s.replacingOccurrences(of: "&", with: " and ")
        s = s.replacingOccurrences(of: #"(?<=\d),(?=\d{3})"#, with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: #"(?<=\d)\.(?=\d)"#, with: " point ", options: .regularExpression)
        s = s.replacingOccurrences(of: "-", with: " ")

        var result: [String] = []
        for raw in s.split(whereSeparator: \.isWhitespace) {
            let token = clean(String(raw))
            guard !token.isEmpty else { continue }
            if let spelled = spellOut(token) {
                result.append(contentsOf: spelled)
            } else {
                result.append(token)
            }
        }
        return result
    }

    /// Keeps letters, digits, and apostrophes inside words.
    static func clean(_ token: String) -> String {
        let kept = token.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) || $0 == "'" }
        var out = String(String.UnicodeScalarView(kept))
        while out.hasPrefix("'") { out.removeFirst() }
        while out.hasSuffix("'") { out.removeLast() }
        return out
    }

    /// "23" -> ["twenty", "three"]. Returns nil for non-integer tokens.
    static func spellOut(_ token: String) -> [String]? {
        guard token.allSatisfy({ $0.isASCII && $0.isNumber }), let value = Int(token) else { return nil }
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "en_US")
        formatter.numberStyle = .spellOut
        guard let spelled = formatter.string(from: NSNumber(value: value)) else { return nil }
        return spelled.replacingOccurrences(of: "-", with: " ").split(separator: " ").map(String.init)
    }
}
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `swift test --package-path Packages/ZclackCore`
Expected: all tests pass (5 + 8 parameterized cases).

- [ ] **Step 5: Commit**

```bash
git add Packages/ZclackCore
git commit -m "feat(core): add text normalizer for WER scoring"
```

---

### Task 3: Word error rate

**Files:**
- Create: `Packages/ZclackCore/Sources/ZclackCore/WordErrorRate.swift`
- Test: `Packages/ZclackCore/Tests/ZclackCoreTests/WordErrorRateTests.swift`

- [ ] **Step 1: Write the failing test**

```swift
import Testing
@testable import ZclackCore

@Test func identicalTextHasZeroErrors() {
    let r = WordErrorRate.compute(reference: "the cat sat", hypothesis: "the cat sat")
    #expect(r == WERResult(referenceWords: 3))
    #expect(r.rate == 0)
}

@Test func countsSubstitution() {
    let r = WordErrorRate.compute(reference: "the cat sat", hypothesis: "the bat sat")
    #expect(r == WERResult(substitutions: 1, referenceWords: 3))
    #expect(abs(r.rate - 1.0 / 3.0) < 1e-9)
}

@Test func countsDeletion() {
    #expect(WordErrorRate.compute(reference: "the cat sat", hypothesis: "the sat")
        == WERResult(deletions: 1, referenceWords: 3))
}

@Test func countsInsertion() {
    #expect(WordErrorRate.compute(reference: "the cat sat", hypothesis: "the cat sat down")
        == WERResult(insertions: 1, referenceWords: 3))
}

@Test func emptyReferenceWithWordsIsFullError() {
    let r = WordErrorRate.compute(reference: "", hypothesis: "hi")
    #expect(r == WERResult(insertions: 1, referenceWords: 0))
    #expect(r.rate == 1)
}

@Test func bothEmptyIsZero() {
    #expect(WordErrorRate.compute(reference: "", hypothesis: "").rate == 0)
}

@Test func formattingDifferencesAreNotErrors() {
    #expect(WordErrorRate.compute(reference: "Hello, world.", hypothesis: "hello world").errors == 0)
}

@Test func resultsAggregateAsCorpusWER() {
    let total = WERResult(substitutions: 1, referenceWords: 3) + WERResult(deletions: 1, referenceWords: 2)
    #expect(abs(total.rate - 2.0 / 5.0) < 1e-9)
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `swift test --package-path Packages/ZclackCore --filter WordErrorRate`
Expected: FAIL, `cannot find 'WordErrorRate' in scope`.

- [ ] **Step 3: Implement**

`Packages/ZclackCore/Sources/ZclackCore/WordErrorRate.swift`:
```swift
import Foundation

public struct WERResult: Sendable, Equatable, Codable {
    public var substitutions: Int
    public var deletions: Int
    public var insertions: Int
    public var referenceWords: Int

    public init(substitutions: Int = 0, deletions: Int = 0, insertions: Int = 0, referenceWords: Int = 0) {
        self.substitutions = substitutions
        self.deletions = deletions
        self.insertions = insertions
        self.referenceWords = referenceWords
    }

    public var errors: Int { substitutions + deletions + insertions }

    public var rate: Double {
        if referenceWords == 0 { return errors == 0 ? 0 : 1 }
        return Double(errors) / Double(referenceWords)
    }

    public static func + (a: WERResult, b: WERResult) -> WERResult {
        WERResult(
            substitutions: a.substitutions + b.substitutions,
            deletions: a.deletions + b.deletions,
            insertions: a.insertions + b.insertions,
            referenceWords: a.referenceWords + b.referenceWords
        )
    }
}

public enum WordErrorRate {
    public static func compute(reference: String, hypothesis: String) -> WERResult {
        align(reference: TextNormalizer.words(reference), hypothesis: TextNormalizer.words(hypothesis))
    }

    /// Levenshtein alignment over words, tracking the error breakdown.
    public static func align(reference r: [String], hypothesis h: [String]) -> WERResult {
        guard !r.isEmpty else { return WERResult(insertions: h.count, referenceWords: 0) }

        struct Cell { var cost: Int; var s: Int; var d: Int; var i: Int }
        var previous = (0...h.count).map { Cell(cost: $0, s: 0, d: 0, i: $0) }

        for row in 1...r.count {
            var current = [Cell(cost: row, s: 0, d: row, i: 0)]
            current.reserveCapacity(h.count + 1)
            for col in stride(from: 1, through: h.count, by: 1) {
                if r[row - 1] == h[col - 1] {
                    current.append(previous[col - 1])
                    continue
                }
                var sub = previous[col - 1]; sub.cost += 1; sub.s += 1
                var del = previous[col]; del.cost += 1; del.d += 1
                var ins = current[col - 1]; ins.cost += 1; ins.i += 1
                current.append([sub, del, ins].min { $0.cost < $1.cost }!)
            }
            previous = current
        }
        let cell = previous[h.count]
        return WERResult(substitutions: cell.s, deletions: cell.d, insertions: cell.i, referenceWords: r.count)
    }
}
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `swift test --package-path Packages/ZclackCore`
Expected: all tests pass.

- [ ] **Step 5: Commit**

```bash
git add Packages/ZclackCore
git commit -m "feat(core): add word error rate with error breakdown"
```

---

### Task 4: LocalAgreement-2 policy

**Files:**
- Create: `Packages/ZclackCore/Sources/ZclackCore/LocalAgreement.swift`
- Test: `Packages/ZclackCore/Tests/ZclackCoreTests/LocalAgreementTests.swift`

Background: LocalAgreement-n (Macháček et al., "Turning Whisper into Real-Time Transcription System", 2023) re-decodes a growing audio buffer and commits the longest common prefix of the last n hypotheses. We implement n = 2 from scratch.

- [ ] **Step 1: Write the failing test**

```swift
import Testing
@testable import ZclackCore

private func w(_ text: String, _ start: Double, _ end: Double) -> TimedWord {
    TimedWord(text: text, span: TimeSpan(start: start, end: end))
}

@Test func firstHypothesisCommitsNothing() {
    var la = LocalAgreement()
    #expect(la.insert([w("hello", 0, 0.5)]).isEmpty)
}

@Test func agreeingPrefixIsCommitted() {
    var la = LocalAgreement()
    _ = la.insert([w("hello", 0, 0.5), w("world", 0.5, 1.0)])
    let newly = la.insert([w("hello", 0, 0.5), w("world", 0.5, 1.0), w("again", 1.0, 1.4)])
    #expect(newly.map(\.text) == ["hello", "world"])
    #expect(la.committedEnd == 1.0)
}

@Test func divergenceStopsCommit() {
    var la = LocalAgreement()
    _ = la.insert([w("the", 0, 0.2), w("cat", 0.2, 0.5), w("sat", 0.5, 0.8)])
    let newly = la.insert([w("the", 0, 0.2), w("cat", 0.2, 0.5), w("sad", 0.5, 0.8), w("on", 0.8, 1.0)])
    #expect(newly.map(\.text) == ["the", "cat"])
}

@Test func comparisonIgnoresCaseAndPunctuation() {
    var la = LocalAgreement()
    _ = la.insert([w("Hello,", 0, 0.5), w("World", 0.5, 1.0)])
    let newly = la.insert([w("hello", 0, 0.5), w("world.", 0.5, 1.0)])
    #expect(newly.map(\.text) == ["hello", "world."])
}

@Test func wordsBeforeCommittedEndAreIgnored() {
    var la = LocalAgreement()
    _ = la.insert([w("a", 0, 0.5), w("b", 0.5, 1.0)])
    _ = la.insert([w("a", 0, 0.5), w("b", 0.5, 1.0), w("c", 1.0, 1.5)])
    let newly = la.insert([w("a", 0, 0.5), w("b", 0.5, 1.0), w("c", 1.0, 1.5), w("d", 1.5, 2.0)])
    #expect(newly.map(\.text) == ["c"])
    #expect(la.committed.map(\.text) == ["a", "b", "c"])
}

@Test func committedTailOverlapIsRemoved() {
    var la = LocalAgreement()
    _ = la.insert([w("hello", 0, 0.5), w("world", 0.5, 1.0)])
    _ = la.insert([w("hello", 0, 0.5), w("world", 0.5, 1.0)])
    // Re-decoded audio repeats "world" with a slightly earlier timestamp.
    #expect(la.insert([w("world", 0.95, 1.2), w("again", 1.2, 1.6)]).isEmpty)
    _ = la.insert([w("again", 1.2, 1.6), w("now", 1.6, 2.0)])
    #expect(la.committed.map(\.text) == ["hello", "world", "again"])
}

@Test func flushCommitsPendingHypothesis() {
    var la = LocalAgreement()
    _ = la.insert([w("a", 0, 0.5), w("b", 0.5, 1.0)])
    #expect(la.flush().map(\.text) == ["a", "b"])
    #expect(la.committed.count == 2)
    #expect(la.flush().isEmpty)
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `swift test --package-path Packages/ZclackCore --filter LocalAgreement`
Expected: FAIL, `cannot find 'LocalAgreement' in scope`.

- [ ] **Step 3: Implement**

`Packages/ZclackCore/Sources/ZclackCore/LocalAgreement.swift`:
```swift
import Foundation

/// LocalAgreement-2: commit the longest common prefix of two consecutive hypotheses.
public struct LocalAgreement: Sendable {
    public private(set) var committed: [TimedWord] = []
    private var previous: [TimedWord] = []
    /// Words starting before `committedEnd - tolerance` are treated as already handled.
    public let tolerance: TimeInterval

    public init(tolerance: TimeInterval = 0.1) {
        self.tolerance = tolerance
    }

    public var committedEnd: TimeInterval { committed.last?.span.end ?? 0 }

    /// Feeds a fresh hypothesis (absolute timestamps). Returns newly committed words.
    public mutating func insert(_ hypothesis: [TimedWord]) -> [TimedWord] {
        let fresh = hypothesis.filter { $0.span.start >= committedEnd - tolerance }
        let current = removingCommittedOverlap(fresh)
        var n = 0
        while n < current.count, n < previous.count, Self.key(current[n]) == Self.key(previous[n]) {
            n += 1
        }
        let newly = Array(current.prefix(n))
        committed.append(contentsOf: newly)
        previous = Array(current.dropFirst(n))
        return newly
    }

    /// Commits whatever the last hypothesis still holds (end of session).
    public mutating func flush() -> [TimedWord] {
        let rest = previous
        committed.append(contentsOf: rest)
        previous = []
        return rest
    }

    /// Drops leading words that repeat the committed tail (1- to 5-gram match).
    private func removingCommittedOverlap(_ words: [TimedWord]) -> [TimedWord] {
        guard !committed.isEmpty, !words.isEmpty else { return words }
        let maxN = min(5, committed.count, words.count)
        for n in stride(from: maxN, through: 1, by: -1) {
            if committed.suffix(n).map(Self.key) == words.prefix(n).map(Self.key) {
                return Array(words.dropFirst(n))
            }
        }
        return words
    }

    static func key(_ word: TimedWord) -> String {
        TextNormalizer.words(word.text).joined(separator: " ")
    }
}
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `swift test --package-path Packages/ZclackCore`
Expected: all tests pass.

- [ ] **Step 5: Commit**

```bash
git add Packages/ZclackCore
git commit -m "feat(core): add LocalAgreement-2 commit policy"
```

---

### Task 5: SampleBuffer and SegmentCutter

**Files:**
- Create: `Packages/ZclackCore/Sources/ZclackCore/Segmentation.swift`
- Test: `Packages/ZclackCore/Tests/ZclackCoreTests/SegmentationTests.swift`

- [ ] **Step 1: Write the failing test**

```swift
import Testing
@testable import ZclackCore

private func buffer(seconds: Double) -> SampleBuffer {
    var b = SampleBuffer()
    let count = Int(seconds * 16_000)
    for chunk in AudioChunk.split((0..<count).map(Float.init)) { b.append(chunk) }
    return b
}

@Test func sliceClampsToBufferAndKeepsPosition() {
    let b = buffer(seconds: 1.0)
    let slice = b.slice(from: 0.5, to: 2.0)
    #expect(slice.count == 8_000)
    #expect(slice.first == 8_000)
    #expect(b.slice(from: -1, to: 0.1).count == 1_600)
}

@Test func cutsPaddedSegment() {
    var cutter = SegmentCutter(padding: 0.2)
    let b = buffer(seconds: 2.0)
    #expect(cutter.handle(.speechStart(0.5), buffer: b) == nil)
    let job = cutter.handle(.speechEnd(1.0), buffer: b)
    #expect(job?.index == 0)
    #expect(job?.span == TimeSpan(start: 0.5, end: 1.0))
    #expect(job?.samples.count == 14_400) // 0.3 s ..< 1.2 s
}

@Test func paddingClampsAtZeroAndBufferEnd() {
    var cutter = SegmentCutter(padding: 0.2)
    let b = buffer(seconds: 1.0)
    _ = cutter.handle(.speechStart(0.1), buffer: b)
    let job = cutter.handle(.speechEnd(0.9), buffer: b)
    #expect(job?.samples.count == 16_000) // 0.0 s ..< 1.0 s
}

@Test func consecutiveSegmentsNeverOverlap() {
    var cutter = SegmentCutter(padding: 0.2)
    let b = buffer(seconds: 2.0)
    _ = cutter.handle(.speechStart(0.5), buffer: b)
    _ = cutter.handle(.speechEnd(1.0), buffer: b)          // cut ends at 1.2 s
    _ = cutter.handle(.speechStart(1.1), buffer: b)
    let second = cutter.handle(.speechEnd(1.5), buffer: b)  // starts at 1.2 s, not 0.9 s
    #expect(second?.index == 1)
    #expect(second?.samples.count == 8_000)
    #expect(second?.samples.first == 19_200)
}

@Test func endWithoutStartIsIgnored() {
    var cutter = SegmentCutter()
    #expect(cutter.handle(.speechEnd(1.0), buffer: buffer(seconds: 1.0)) == nil)
}

@Test func finishClosesOpenSegment() {
    var cutter = SegmentCutter(padding: 0.2)
    let b = buffer(seconds: 1.0)
    _ = cutter.handle(.speechStart(0.4), buffer: b)
    let job = cutter.finish(buffer: b)
    #expect(job?.span == TimeSpan(start: 0.4, end: 1.0))
    #expect(cutter.finish(buffer: b) == nil)
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `swift test --package-path Packages/ZclackCore --filter Segment`
Expected: FAIL, `cannot find 'SampleBuffer' in scope`.

- [ ] **Step 3: Implement**

`Packages/ZclackCore/Sources/ZclackCore/Segmentation.swift`:
```swift
import Foundation

/// Session audio kept in RAM only, addressable by time.
public struct SampleBuffer: Sendable {
    public private(set) var samples: [Float] = []

    public init() {}

    public var duration: TimeInterval { Double(samples.count) / Double(AudioChunk.sampleRate) }

    public mutating func append(_ chunk: AudioChunk) {
        precondition(chunk.startSample == samples.count, "chunks must be contiguous")
        samples.append(contentsOf: chunk.samples)
    }

    public func slice(from start: TimeInterval, to end: TimeInterval) -> [Float] {
        let rate = Double(AudioChunk.sampleRate)
        let lo = max(0, min(samples.count, Int((start * rate).rounded())))
        let hi = max(lo, min(samples.count, Int((end * rate).rounded())))
        return Array(samples[lo..<hi])
    }
}

/// One closed utterance, ready for pass 2.
public struct SegmentJob: Sendable, Equatable {
    public let index: Int
    /// Speech span reported by the detector.
    public let span: TimeSpan
    /// Padded audio for pass 2.
    public let samples: [Float]
}

/// Turns detector boundaries into padded, non-overlapping audio segments.
public struct SegmentCutter: Sendable {
    public let padding: TimeInterval
    private var openStart: TimeInterval?
    private var lastCutEnd: TimeInterval = 0
    private var nextIndex = 0

    public init(padding: TimeInterval = 0.2) {
        self.padding = padding
    }

    public var isOpen: Bool { openStart != nil }

    public mutating func handle(_ boundary: UtteranceBoundary, buffer: SampleBuffer) -> SegmentJob? {
        switch boundary {
        case .speechStart(let time):
            if openStart == nil { openStart = time }
            return nil
        case .speechEnd(let time):
            return close(at: time, buffer: buffer)
        }
    }

    /// Closes an utterance still open when audio ends.
    public mutating func finish(buffer: SampleBuffer) -> SegmentJob? {
        close(at: buffer.duration, buffer: buffer)
    }

    private mutating func close(at end: TimeInterval, buffer: SampleBuffer) -> SegmentJob? {
        guard let start = openStart else { return nil }
        openStart = nil
        let from = max(start - padding, lastCutEnd)
        let to = min(end + padding, buffer.duration)
        lastCutEnd = to
        let job = SegmentJob(
            index: nextIndex,
            span: TimeSpan(start: start, end: end),
            samples: buffer.slice(from: from, to: to)
        )
        nextIndex += 1
        return job
    }
}
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `swift test --package-path Packages/ZclackCore`
Expected: all tests pass.

- [ ] **Step 5: Commit**

```bash
git add Packages/ZclackCore
git commit -m "feat(core): add session sample buffer and padded segment cutter"
```

---

### Task 6: Metrics, event recorder, transcript assembly

**Files:**
- Create: `Packages/ZclackCore/Sources/ZclackCore/Metrics.swift`
- Test: `Packages/ZclackCore/Tests/ZclackCoreTests/MetricsTests.swift`

- [ ] **Step 1: Write the failing test**

```swift
import Testing
@testable import ZclackCore

private func approx(_ a: Double?, _ b: Double) -> Bool { a.map { abs($0 - b) < 1e-9 } ?? false }

@Test func latencyIgnoresEmptyHypotheses() {
    let events = [
        TimedEvent(wallClock: 0.9, event: .hypothesis(text: " ", audioEnd: 0.8)),
        TimedEvent(wallClock: 1.0, event: .hypothesis(text: "hi", audioEnd: 0.9)),
        TimedEvent(wallClock: 2.0, event: .confirmed(text: "hi there", span: TimeSpan(start: 0.5, end: 1.5))),
        TimedEvent(wallClock: 3.5, event: .confirmed(text: "again", span: TimeSpan(start: 2.0, end: 3.0))),
    ]
    let report = LatencyCalculator.compute(events: events, speechOnset: 0.5, audioDuration: 3.2, finishedAt: 3.6)
    #expect(approx(report.firstWord, 0.5))
    #expect(report.confirmLatencies.count == 2)
    #expect(approx(report.confirmLatencies[0], 0.5))
    #expect(approx(report.confirmLatencies[1], 0.5))
    #expect(approx(report.stopToFinal, 0.4))
}

@Test func latencyWithNoTextHasNoFirstWord() {
    let report = LatencyCalculator.compute(events: [], speechOnset: 0, audioDuration: 1, finishedAt: 1.2)
    #expect(report.firstWord == nil)
    #expect(report.confirmLatencies.isEmpty)
}

@Test func percentilesInterpolate() {
    #expect(approx(Stats.percentile([4, 1, 3, 2], 50), 2.5))
    #expect(approx(Stats.percentile([4, 1, 3, 2], 90), 3.7))
    #expect(approx(Stats.percentile([4, 1, 3, 2], 0), 1))
    #expect(approx(Stats.percentile([4, 1, 3, 2], 100), 4))
    #expect(Stats.median([]) == nil)
}

@Test func finalTranscriptOrdersConfirmedBySpan() {
    let events: [RecognitionEvent] = [
        .confirmed(text: "world", span: TimeSpan(start: 1, end: 2)),
        .hypothesis(text: "ignored", audioEnd: 2),
        .confirmed(text: " hello ", span: TimeSpan(start: 0, end: 1)),
        .confirmed(text: "", span: TimeSpan(start: 2, end: 3)),
    ]
    #expect(Transcript.final(from: events) == "hello world")
}

@Test func recorderTimestampsAreMonotonic() {
    let recorder = EventRecorder()
    recorder.record(.hypothesis(text: "a", audioEnd: 0))
    recorder.record(.hypothesis(text: "b", audioEnd: 0))
    let timed = recorder.timedEvents
    #expect(timed.count == 2)
    #expect(timed[0].wallClock <= timed[1].wallClock)
    #expect(recorder.events.map(\.text) == ["a", "b"])
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `swift test --package-path Packages/ZclackCore --filter "latency|percentiles|finalTranscript|recorder"`
Expected: FAIL, `cannot find 'TimedEvent' in scope`.

- [ ] **Step 3: Implement**

`Packages/ZclackCore/Sources/ZclackCore/Metrics.swift`:
```swift
import Foundation
import Synchronization

public struct TimedEvent: Sendable, Equatable {
    /// Seconds since audio feed started. In real-time replay, audio time t is fed at wall time t.
    public let wallClock: TimeInterval
    public let event: RecognitionEvent

    public init(wallClock: TimeInterval, event: RecognitionEvent) {
        self.wallClock = wallClock
        self.event = event
    }
}

/// Thread-safe event log stamped with elapsed time since `start`.
public final class EventRecorder: Sendable {
    private let start: ContinuousClock.Instant
    private let storage = Mutex<[TimedEvent]>([])

    public init(start: ContinuousClock.Instant = ContinuousClock.now) {
        self.start = start
    }

    public func record(_ event: RecognitionEvent) {
        let stamp = elapsed()
        storage.withLock { $0.append(TimedEvent(wallClock: stamp, event: event)) }
    }

    public var timedEvents: [TimedEvent] { storage.withLock { $0 } }
    public var events: [RecognitionEvent] { timedEvents.map(\.event) }

    public func elapsed() -> TimeInterval {
        let parts = start.duration(to: ContinuousClock.now).components
        return Double(parts.seconds) + Double(parts.attoseconds) / 1e18
    }
}

public struct LatencyReport: Sendable, Equatable, Codable {
    /// Speech onset to first non-empty text.
    public var firstWord: TimeInterval?
    /// For each confirmed event: wall time minus the end of its audio span.
    public var confirmLatencies: [TimeInterval]
    /// End of audio feed to pipeline completion.
    public var stopToFinal: TimeInterval
}

public enum LatencyCalculator {
    public static func compute(
        events: [TimedEvent],
        speechOnset: TimeInterval,
        audioDuration: TimeInterval,
        finishedAt: TimeInterval
    ) -> LatencyReport {
        let first = events.first { !$0.event.text.trimmingCharacters(in: .whitespaces).isEmpty }
        let confirms: [TimeInterval] = events.compactMap { timed in
            guard case .confirmed(_, let span) = timed.event else { return nil }
            return max(0, timed.wallClock - span.end)
        }
        return LatencyReport(
            firstWord: first.map { max(0, $0.wallClock - speechOnset) },
            confirmLatencies: confirms,
            stopToFinal: max(0, finishedAt - audioDuration)
        )
    }
}

public enum Stats {
    /// Linear-interpolated percentile, p in 0...100.
    public static func percentile(_ values: [Double], _ p: Double) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let rank = p / 100 * Double(sorted.count - 1)
        let lo = Int(rank.rounded(.down))
        let hi = Int(rank.rounded(.up))
        return sorted[lo] + (sorted[hi] - sorted[lo]) * (rank - Double(lo))
    }

    public static func median(_ values: [Double]) -> Double? { percentile(values, 50) }
}

public enum Transcript {
    /// Final text: all confirmed segments ordered by audio start time.
    public static func final(from events: [RecognitionEvent]) -> String {
        events.enumerated()
            .compactMap { offset, event -> (TimeInterval, Int, String)? in
                guard case .confirmed(let text, let span) = event else { return nil }
                return (span.start, offset, text.trimmingCharacters(in: .whitespaces))
            }
            .sorted { ($0.0, $0.1) < ($1.0, $1.1) }
            .map(\.2)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }
}
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `swift test --package-path Packages/ZclackCore`
Expected: all tests pass.

- [ ] **Step 5: Commit**

```bash
git add Packages/ZclackCore
git commit -m "feat(core): add latency metrics, event recorder, transcript assembly"
```

---

### Task 7: TwoPassPipeline

**Files:**
- Create: `Packages/ZclackCore/Sources/ZclackCore/TwoPassPipeline.swift`
- Test: `Packages/ZclackCore/Tests/ZclackCoreTests/TwoPassPipelineTests.swift`

- [ ] **Step 1: Write the failing test**

```swift
import Testing
@testable import ZclackCore

/// Emits a *confirmed* "p1" per chunk, so we can check the pipeline downgrades it.
private struct FakePass1: StreamingRecognizer {
    func prepare() async throws {}
    func run(audio: AsyncStream<AudioChunk>, emit: @escaping @Sendable (RecognitionEvent) -> Void) async throws {
        for await chunk in audio {
            emit(.confirmed(text: "p1", span: TimeSpan(start: chunk.startTime, end: chunk.endTime)))
        }
    }
}

/// Returns scripted boundaries keyed by chunk.startSample.
private actor ScriptedDetector: UtteranceDetector {
    let script: [Int: [UtteranceBoundary]]
    let trailing: [UtteranceBoundary]
    init(_ script: [Int: [UtteranceBoundary]], trailing: [UtteranceBoundary] = []) {
        self.script = script
        self.trailing = trailing
    }
    func prepare() async throws {}
    func process(_ chunk: AudioChunk) async throws -> [UtteranceBoundary] { script[chunk.startSample] ?? [] }
    func flush() async -> [UtteranceBoundary] { trailing }
}

private struct CountingPass2: SegmentRecognizer {
    func prepare() async throws {}
    func transcribe(samples: [Float]) async throws -> String { "seg\(samples.count)" }
}

private func run(chunks: Int, detector: ScriptedDetector) async throws -> [RecognitionEvent] {
    let pipeline = TwoPassPipeline(pass1: FakePass1(), detector: detector, pass2: CountingPass2(), padding: 0.2)
    let recorder = EventRecorder()
    let audio = AsyncStream.of(AudioChunk.split(Array(repeating: 0, count: chunks * 1600)))
    try await pipeline.run(audio: audio) { recorder.record($0) }
    return recorder.events
}

private func confirmed(_ events: [RecognitionEvent]) -> [RecognitionEvent] {
    events.filter { if case .confirmed = $0 { true } else { false } }
}

@Test func pass1IsDowngradedAndSegmentIsConfirmed() async throws {
    let events = try await run(chunks: 20, detector: ScriptedDetector([
        3_200: [.speechStart(0.2)],
        17_600: [.speechEnd(1.0)],   // buffer holds 1.2 s when this fires
    ]))
    #expect(events.filter { if case .hypothesis("p1", _) = $0 { true } else { false } }.count == 20)
    #expect(confirmed(events) == [.confirmed(text: "seg19200", span: TimeSpan(start: 0.2, end: 1.0))])
}

@Test func openUtteranceIsClosedAtEndOfAudio() async throws {
    let events = try await run(chunks: 10, detector: ScriptedDetector([3_200: [.speechStart(0.2)]]))
    #expect(confirmed(events) == [.confirmed(text: "seg16000", span: TimeSpan(start: 0.2, end: 1.0))])
}

@Test func detectorFlushBoundariesAreHonored() async throws {
    let events = try await run(chunks: 10, detector: ScriptedDetector(
        [3_200: [.speechStart(0.2)]], trailing: [.speechEnd(0.9)]))
    #expect(confirmed(events) == [.confirmed(text: "seg16000", span: TimeSpan(start: 0.2, end: 0.9))])
}

@Test func segmentsAreConfirmedInOrder() async throws {
    let events = try await run(chunks: 20, detector: ScriptedDetector([
        3_200: [.speechStart(0.2)],
        9_600: [.speechEnd(0.5)],    // cut 0.0 ..< 0.7 s
        12_800: [.speechStart(0.8)],
        17_600: [.speechEnd(1.0)],   // cut 0.7 ..< 1.2 s
    ]))
    #expect(Transcript.final(from: events) == "seg11200 seg8000")
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `swift test --package-path Packages/ZclackCore --filter TwoPass`
Expected: FAIL, `cannot find 'TwoPassPipeline' in scope`.

- [ ] **Step 3: Implement**

`Packages/ZclackCore/Sources/ZclackCore/TwoPassPipeline.swift`:
```swift
import Foundation

/// Pass 1 streams hypotheses; when the detector closes an utterance, pass 2 re-transcribes
/// that padded segment and emits confirmed text. Pass 2 never blocks pass 1.
public struct TwoPassPipeline: StreamingRecognizer {
    let pass1: any StreamingRecognizer
    let detector: any UtteranceDetector
    let pass2: any SegmentRecognizer
    let padding: TimeInterval

    public init(
        pass1: any StreamingRecognizer,
        detector: any UtteranceDetector,
        pass2: any SegmentRecognizer,
        padding: TimeInterval = 0.2
    ) {
        self.pass1 = pass1
        self.detector = detector
        self.pass2 = pass2
        self.padding = padding
    }

    public func prepare() async throws {
        try await pass1.prepare()
        try await detector.prepare()
        try await pass2.prepare()
    }

    public func run(audio: AsyncStream<AudioChunk>, emit: @escaping @Sendable (RecognitionEvent) -> Void) async throws {
        let (pass1Audio, pass1Input) = AsyncStream<AudioChunk>.makeStream()
        let (jobs, jobInput) = AsyncStream<SegmentJob>.makeStream()
        let pass1 = self.pass1
        let pass2 = self.pass2

        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask {
                try await pass1.run(audio: pass1Audio) { emit($0.asHypothesis) }
            }
            group.addTask {
                for await job in jobs {
                    let text = try await pass2.transcribe(samples: job.samples)
                    emit(.confirmed(text: text, span: job.span))
                }
            }

            var buffer = SampleBuffer()
            var cutter = SegmentCutter(padding: padding)
            for await chunk in audio {
                pass1Input.yield(chunk)
                buffer.append(chunk)
                for boundary in try await detector.process(chunk) {
                    if let job = cutter.handle(boundary, buffer: buffer) { jobInput.yield(job) }
                }
            }
            pass1Input.finish()
            for boundary in await detector.flush() {
                if let job = cutter.handle(boundary, buffer: buffer) { jobInput.yield(job) }
            }
            if let job = cutter.finish(buffer: buffer) { jobInput.yield(job) }
            jobInput.finish()
            try await group.waitForAll()
        }
    }
}
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `swift test --package-path Packages/ZclackCore`
Expected: all tests pass.

- [ ] **Step 5: Commit**

```bash
git add Packages/ZclackCore
git commit -m "feat(core): add two-pass pipeline orchestrating pass 1, VAD and pass 2"
```

---

### Task 8: ZclackAudio (format conversion, file I/O, microphone)

**Files:**
- Modify: `Packages/ZclackCore/Package.swift`
- Create: `Packages/ZclackCore/Sources/ZclackAudio/AudioFormats.swift`
- Create: `Packages/ZclackCore/Sources/ZclackAudio/PCMConverter.swift`
- Create: `Packages/ZclackCore/Sources/ZclackAudio/AudioFileLoader.swift`
- Create: `Packages/ZclackCore/Sources/ZclackAudio/MicrophoneSource.swift`
- Test: `Packages/ZclackCore/Tests/ZclackAudioTests/AudioIOTests.swift`

- [ ] **Step 1: Add the target to the manifest**

Replace `Packages/ZclackCore/Package.swift` with:
```swift
// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "ZclackCore",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "ZclackCore", targets: ["ZclackCore"]),
        .library(name: "ZclackAudio", targets: ["ZclackAudio"]),
    ],
    targets: [
        .target(name: "ZclackCore"),
        .target(name: "ZclackAudio", dependencies: ["ZclackCore"]),
        .testTarget(name: "ZclackCoreTests", dependencies: ["ZclackCore"]),
        .testTarget(name: "ZclackAudioTests", dependencies: ["ZclackAudio"]),
    ]
)
```

- [ ] **Step 2: Write the failing test**

`Packages/ZclackCore/Tests/ZclackAudioTests/AudioIOTests.swift`:
```swift
import AVFoundation
import Foundation
import Testing
@testable import ZclackAudio

private func sine(count: Int, rate: Double) -> [Float] {
    (0..<count).map { Float(sin(2 * Double.pi * 440 * Double($0) / rate)) * 0.5 }
}

private func tempURL(_ ext: String) -> URL {
    FileManager.default.temporaryDirectory.appending(path: "zclack-\(UUID().uuidString).\(ext)")
}

@Test func converts48kTo16k() throws {
    let format48 = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 1, interleaved: false)!
    let input = try AVAudioPCMBuffer.make(samples: sine(count: 24_000, rate: 48_000), format: format48)
    let output = try PCMConverter(from: format48, to: AudioFormats.pipeline).convert(input, isFinal: true)
    #expect(abs(Int(output.frameLength) - 8_000) <= 160)
}

@Test func wavRoundTripPreservesSamples() throws {
    let url = tempURL("wav")
    defer { try? FileManager.default.removeItem(at: url) }
    let samples = sine(count: 16_000, rate: 16_000)
    try AudioFileLoader.writeWAV(samples: samples, to: url)
    let loaded = try AudioFileLoader.loadPipelineSamples(url: url)
    #expect(loaded.count == 16_000)
    let maxDiff = zip(samples, loaded).map { abs($0 - $1) }.max() ?? 1
    #expect(maxDiff < 1e-3)
}

@Test func stereo44kFileLoadsAsMono16k() throws {
    let url = tempURL("caf")
    defer { try? FileManager.default.removeItem(at: url) }
    let stereo = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 44_100, channels: 2, interleaved: false)!
    let buffer = AVAudioPCMBuffer(pcmFormat: stereo, frameCapacity: 44_100)!
    buffer.frameLength = 44_100
    let tone = sine(count: 44_100, rate: 44_100)
    for channel in 0..<2 {
        tone.withUnsafeBufferPointer { buffer.floatChannelData![channel].update(from: $0.baseAddress!, count: tone.count) }
    }
    let file = try AVAudioFile(forWriting: url, settings: stereo.settings, commonFormat: .pcmFormatFloat32, interleaved: false)
    try file.write(from: buffer)
    let loaded = try AudioFileLoader.loadPipelineSamples(url: url)
    #expect(abs(loaded.count - 16_000) <= 320)
}
```

- [ ] **Step 3: Run test to verify it fails**

Run: `swift test --package-path Packages/ZclackCore --filter AudioIO`
Expected: FAIL, `no such module 'ZclackAudio'` or missing symbols.

- [ ] **Step 4: Implement formats and buffer helpers**

`Packages/ZclackCore/Sources/ZclackAudio/AudioFormats.swift`:
```swift
@preconcurrency import AVFoundation
import ZclackCore

public enum AudioFormats {
    /// 16 kHz mono Float32, non-interleaved: the pipeline's canonical format.
    public static let pipeline = AVAudioFormat(
        commonFormat: .pcmFormatFloat32,
        sampleRate: Double(AudioChunk.sampleRate),
        channels: 1,
        interleaved: false
    )!
}

public enum AudioIOError: Error, Equatable {
    case converterUnavailable
    case conversionFailed(String)
    case bufferAllocationFailed
}

extension AVAudioPCMBuffer {
    public static func make(samples: [Float], format: AVAudioFormat = AudioFormats.pipeline) throws -> AVAudioPCMBuffer {
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(max(samples.count, 1))) else {
            throw AudioIOError.bufferAllocationFailed
        }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        if let destination = buffer.floatChannelData?[0] {
            samples.withUnsafeBufferPointer { source in
                if let base = source.baseAddress { destination.update(from: base, count: samples.count) }
            }
        }
        return buffer
    }

    /// First channel as Float samples (pipeline buffers are mono).
    public func monoFloatSamples() -> [Float] {
        guard let data = floatChannelData else { return [] }
        return Array(UnsafeBufferPointer(start: data[0], count: Int(frameLength)))
    }
}
```

- [ ] **Step 5: Implement the converter**

`Packages/ZclackCore/Sources/ZclackAudio/PCMConverter.swift`:
```swift
@preconcurrency import AVFoundation

/// Wraps AVAudioConverter for streaming use. Not thread-safe: use from one task at a time.
public final class PCMConverter: @unchecked Sendable {
    public let inputFormat: AVAudioFormat
    public let outputFormat: AVAudioFormat
    private let converter: AVAudioConverter?

    public init(from inputFormat: AVAudioFormat, to outputFormat: AVAudioFormat) throws {
        self.inputFormat = inputFormat
        self.outputFormat = outputFormat
        if inputFormat == outputFormat {
            converter = nil
            return
        }
        guard let converter = AVAudioConverter(from: inputFormat, to: outputFormat) else {
            throw AudioIOError.converterUnavailable
        }
        converter.downmix = true
        converter.primeMethod = .none
        self.converter = converter
    }

    /// Converts one buffer. Pass `isFinal: true` on the last buffer to drain resampler state.
    public func convert(_ input: AVAudioPCMBuffer, isFinal: Bool = false) throws -> AVAudioPCMBuffer {
        guard let converter else { return input }
        let ratio = outputFormat.sampleRate / inputFormat.sampleRate
        let capacity = AVAudioFrameCount((Double(input.frameLength) * ratio).rounded(.up)) + 1024
        guard let output = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: capacity) else {
            throw AudioIOError.bufferAllocationFailed
        }
        var supplied = false
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { _, inputStatus in
            if supplied {
                inputStatus.pointee = isFinal ? .endOfStream : .noDataNow
                return nil
            }
            supplied = true
            inputStatus.pointee = .haveData
            return input
        }
        if status == .error {
            throw AudioIOError.conversionFailed(error?.localizedDescription ?? "unknown")
        }
        return output
    }
}
```
If the compiler rejects the captured `var supplied` under strict concurrency, change its declaration to `nonisolated(unsafe) var supplied = false`; the block runs synchronously inside `convert`.

- [ ] **Step 6: Implement file I/O**

`Packages/ZclackCore/Sources/ZclackAudio/AudioFileLoader.swift`:
```swift
@preconcurrency import AVFoundation
import ZclackCore

public enum AudioFileLoader {
    /// Reads any Core Audio–readable file and returns 16 kHz mono Float32 samples.
    public static func loadPipelineSamples(url: URL) throws -> [Float] {
        let file = try AVAudioFile(forReading: url)
        let format = file.processingFormat
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(file.length)) else {
            throw AudioIOError.bufferAllocationFailed
        }
        try file.read(into: buffer)
        let converter = try PCMConverter(from: format, to: AudioFormats.pipeline)
        return try converter.convert(buffer, isFinal: true).monoFloatSamples()
    }

    /// Writes 16 kHz mono samples as a 16-bit PCM WAV file.
    public static func writeWAV(samples: [Float], to url: URL) throws {
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: Double(AudioChunk.sampleRate),
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
        ]
        let file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        try file.write(from: .make(samples: samples))
    }
}
```

- [ ] **Step 7: Implement the microphone source**

`Packages/ZclackCore/Sources/ZclackAudio/MicrophoneSource.swift`:
```swift
@preconcurrency import AVFoundation
import ZclackCore

/// Captures the default input device as 16 kHz mono chunks. Audio stays in memory.
public final class MicrophoneSource: @unchecked Sendable {
    private let engine = AVAudioEngine()
    private var continuation: AsyncStream<AudioChunk>.Continuation?

    public init() {}

    public static func requestPermission() async -> Bool {
        await AVCaptureDevice.requestAccess(for: .audio)
    }

    public func start() throws -> AsyncStream<AudioChunk> {
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        let converter = try PCMConverter(from: format, to: AudioFormats.pipeline)
        let (stream, continuation) = AsyncStream<AudioChunk>.makeStream()
        self.continuation = continuation
        let counter = SampleCounter()

        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            guard let converted = try? converter.convert(buffer) else { return }
            let samples = converted.monoFloatSamples()
            guard !samples.isEmpty else { return }
            continuation.yield(AudioChunk(samples: samples, startSample: counter.value))
            counter.value += samples.count
        }
        try engine.start()
        return stream
    }

    public func stop() {
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        continuation?.finish()
        continuation = nil
    }
}

/// Mutated only on the audio tap thread.
private final class SampleCounter: @unchecked Sendable {
    var value = 0
}
```

- [ ] **Step 8: Run tests to verify they pass**

Run: `swift test --package-path Packages/ZclackCore`
Expected: all ZclackCore and ZclackAudio tests pass.

- [ ] **Step 9: Commit**

```bash
git add Packages/ZclackCore
git commit -m "feat(audio): add PCM conversion, WAV I/O and microphone source"
```

---

### Task 9: AppleSpeechEngine (pipeline A, pass 1 of B)

**Files:**
- Create: `Packages/ZclackEngines/Package.swift`
- Create: `Packages/ZclackEngines/Sources/AppleSpeechEngine/AppleStreamingRecognizer.swift`
- Create: `Tests/fixtures/smoke/fox.aiff`
- Test: `Packages/ZclackEngines/Tests/AppleSpeechEngineTests/AppleStreamingRecognizerTests.swift`

API reference (verified in the macOS 27.2 SDK `Speech.swiftinterface`): `SpeechTranscriber(locale:transcriptionOptions:reportingOptions:attributeOptions:)`, `ReportingOption.volatileResults/.fastResults`, `SpeechAnalyzer(modules:)`, `bestAvailableAudioFormat(compatibleWith:)`, `prepareToAnalyze(in:)`, `analyzeSequence(_:) -> CMTime?`, `finalizeAndFinish(through:)`, `AssetInventory.status(forModules:)`, `assetInstallationRequest(supporting:)`, `Result.isFinal`, `Result.range`.

- [ ] **Step 1: Generate the smoke fixture**

Run:
```bash
mkdir -p Tests/fixtures/smoke
say -o Tests/fixtures/smoke/fox.aiff "The quick brown fox jumps over the lazy dog."
afinfo Tests/fixtures/smoke/fox.aiff | head -5
```
Expected: `afinfo` prints `File type ID: AIFF` and a duration of about 2–4 s.

- [ ] **Step 2: Create the engines manifest (Apple engine only for now)**

`Packages/ZclackEngines/Package.swift`:
```swift
// swift-tools-version: 6.2
import PackageDescription

let core: [Target.Dependency] = [
    .product(name: "ZclackCore", package: "ZclackCore"),
    .product(name: "ZclackAudio", package: "ZclackCore"),
]

let package = Package(
    name: "ZclackEngines",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "AppleSpeechEngine", targets: ["AppleSpeechEngine"]),
    ],
    dependencies: [
        .package(path: "../ZclackCore"),
    ],
    targets: [
        .target(name: "AppleSpeechEngine", dependencies: core),
        .testTarget(name: "AppleSpeechEngineTests", dependencies: ["AppleSpeechEngine"] + core),
    ]
)
```

- [ ] **Step 3: Write the failing integration test**

`Packages/ZclackEngines/Tests/AppleSpeechEngineTests/AppleStreamingRecognizerTests.swift`:
```swift
import Foundation
import Testing
import ZclackAudio
import ZclackCore
@testable import AppleSpeechEngine

private let integration = ProcessInfo.processInfo.environment["ZCLACK_INTEGRATION"] == "1"

private func repoRoot(_ file: String = #filePath) -> URL {
    var url = URL(filePath: file)
    for _ in 0..<5 { url.deleteLastPathComponent() }
    return url
}

@Test(.enabled(if: integration))
func transcribesSmokeFixture() async throws {
    let samples = try AudioFileLoader.loadPipelineSamples(url: repoRoot().appending(path: "Tests/fixtures/smoke/fox.aiff"))
    let recognizer = AppleStreamingRecognizer()
    try await recognizer.prepare()
    let recorder = EventRecorder()
    try await recognizer.run(audio: .of(AudioChunk.split(samples))) { recorder.record($0) }

    let text = Transcript.final(from: recorder.events)
    let wer = WordErrorRate.compute(reference: "The quick brown fox jumps over the lazy dog.", hypothesis: text)
    #expect(wer.rate < 0.2, "transcript: \(text)")
    #expect(recorder.events.contains { if case .hypothesis = $0 { true } else { false } })
}

@Test func reportsAssetStatusWithoutThrowing() async {
    let status = await AppleStreamingRecognizer().assetStatus()
    print("Apple speech asset status: \(status)")
}
```

- [ ] **Step 4: Run test to verify it fails**

Run: `swift test --package-path Packages/ZclackEngines`
Expected: build FAILS, `cannot find 'AppleStreamingRecognizer' in scope`.

- [ ] **Step 5: Implement**

`Packages/ZclackEngines/Sources/AppleSpeechEngine/AppleStreamingRecognizer.swift`:
```swift
@preconcurrency import AVFoundation
import Foundation
import Speech
import ZclackAudio
import ZclackCore

public enum AppleSpeechError: Error, Equatable {
    case unavailable
    case unsupportedLocale(String)
    case assetsNotInstalled
    case noCompatibleAudioFormat
}

/// macOS SpeechAnalyzer + SpeechTranscriber. Volatile results become hypotheses,
/// finalized results become confirmed text.
public struct AppleStreamingRecognizer: StreamingRecognizer {
    public let locale: Locale

    public init(locale: Locale = Locale(identifier: "en-US")) {
        self.locale = locale
    }

    func makeTranscriber() -> SpeechTranscriber {
        SpeechTranscriber(
            locale: locale,
            transcriptionOptions: [],
            reportingOptions: [.volatileResults, .fastResults],
            attributeOptions: [.audioTimeRange]
        )
    }

    public func assetStatus() async -> AssetInventory.Status {
        await AssetInventory.status(forModules: [makeTranscriber()])
    }

    /// Asks macOS to download the speech model. Call only after the user agrees:
    /// the OS (not zclack) contacts Apple.
    public func installAssets() async throws {
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [makeTranscriber()]) {
            try await request.downloadAndInstall()
        }
    }

    public func prepare() async throws {
        guard SpeechTranscriber.isAvailable else { throw AppleSpeechError.unavailable }
        guard await SpeechTranscriber.supportedLocale(equivalentTo: locale) != nil else {
            throw AppleSpeechError.unsupportedLocale(locale.identifier)
        }
        guard await assetStatus() == .installed else { throw AppleSpeechError.assetsNotInstalled }
    }

    public func run(audio: AsyncStream<AudioChunk>, emit: @escaping @Sendable (RecognitionEvent) -> Void) async throws {
        let transcriber = makeTranscriber()
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
            throw AppleSpeechError.noCompatibleAudioFormat
        }
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        try await analyzer.prepareToAnalyze(in: format)
        let converter = try PCMConverter(from: AudioFormats.pipeline, to: format)

        let results = Task {
            for try await result in transcriber.results {
                let text = String(result.text.characters)
                if result.isFinal {
                    emit(.confirmed(text: text, span: TimeSpan(result.range)))
                } else {
                    emit(.hypothesis(text: text, audioEnd: result.range.end.seconds))
                }
            }
        }

        let inputs = AsyncStream<AnalyzerInput> { continuation in
            let feeder = Task {
                for await chunk in audio {
                    guard let buffer = try? converter.convert(.make(samples: chunk.samples)),
                          buffer.frameLength > 0 else { continue }
                    continuation.yield(AnalyzerInput(buffer: buffer))
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in feeder.cancel() }
        }

        do {
            if let last = try await analyzer.analyzeSequence(inputs) {
                try await analyzer.finalizeAndFinish(through: last)
            } else {
                await analyzer.cancelAndFinishNow()
            }
        } catch {
            await analyzer.cancelAndFinishNow()
            results.cancel()
            throw error
        }
        try await results.value
    }
}

extension TimeSpan {
    init(_ range: CMTimeRange) {
        self.init(start: range.start.seconds, end: range.end.seconds)
    }
}
```

- [ ] **Step 6: Run unit tests**

Run: `swift test --package-path Packages/ZclackEngines`
Expected: build succeeds; `reportsAssetStatusWithoutThrowing` passes and prints a status; `transcribesSmokeFixture` is skipped.

- [ ] **Step 7: Run the integration test**

If the printed status is not `installed`, do not install it from here. Asset installation is done with owner consent in Task 13. Come back to this step after Task 13.

Run: `ZCLACK_INTEGRATION=1 swift test --package-path Packages/ZclackEngines --filter transcribesSmokeFixture`
Expected: PASS.

If the test process aborts with a message that the app must have an `NSSpeechRecognitionUsageDescription` key, record that finding in `docs/spike/report.md` ("Notes") and continue. The spike CLI embeds an Info.plist (Task 13), which covers this case.

- [ ] **Step 8: Commit**

```bash
git add Packages/ZclackEngines Tests/fixtures/smoke
git commit -m "feat(engines): add Apple SpeechAnalyzer streaming recognizer"
```

---

### Task 10: FluidAudioEngine (Parakeet pass 2, Silero VAD, speech onset)

**Files:**
- Modify: `Packages/ZclackEngines/Package.swift`
- Create: `Packages/ZclackEngines/Sources/FluidAudioEngine/FluidModelFetcher.swift`
- Create: `Packages/ZclackEngines/Sources/FluidAudioEngine/ParakeetSegmentRecognizer.swift`
- Create: `Packages/ZclackEngines/Sources/FluidAudioEngine/SileroUtteranceDetector.swift`
- Create: `Packages/ZclackEngines/Sources/FluidAudioEngine/SpeechOnsetDetector.swift`
- Test: `Packages/ZclackEngines/Tests/FluidAudioEngineTests/FluidAudioEngineTests.swift`

API reference (verified in FluidAudio 0.18.5 source): `AsrModels.download(to:version:)`, `AsrModels.load(from:version:)`, `AsrManager(config:)`, `loadModels(_:)`, `decoderLayerCount`, `TdtDecoderState.make(decoderLayers:)`, `transcribe(_ samples: [Float], decoderState: inout TdtDecoderState) -> ASRResult` (`.text`, `.tokenTimings`), `VadManager(config:modelDirectory:)` loads from `<dir>/Models/silero-vad-coreml` and downloads if missing, `VadManager.chunkSize == 4096`, `processStreamingChunk(_:state:config:returnSeconds:timeResolution:) -> VadStreamResult` (`.state`, `.event?.kind`, `.event?.time`), `segmentSpeech(_:config:) -> [VadSegment]`, `ModelHub.offlineMode`.

**Licensing note:** FluidAudio's default traits pull a prebuilt `NemoTextProcessing.xcframework` binary plus TTS and diarization code. We disable all traits (`traits: []`) so only ASR + VAD compile. `FastClusterWrapper` and `MachTaskSelfWrapper` are still linked and get recorded in Task 12.

- [ ] **Step 1: Add FluidAudio to the manifest**

Replace `Packages/ZclackEngines/Package.swift` with:
```swift
// swift-tools-version: 6.2
import PackageDescription

let core: [Target.Dependency] = [
    .product(name: "ZclackCore", package: "ZclackCore"),
    .product(name: "ZclackAudio", package: "ZclackCore"),
]

let package = Package(
    name: "ZclackEngines",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "AppleSpeechEngine", targets: ["AppleSpeechEngine"]),
        .library(name: "FluidAudioEngine", targets: ["FluidAudioEngine"]),
    ],
    dependencies: [
        .package(path: "../ZclackCore"),
        // Apache-2.0. traits: [] drops the prebuilt NemoTextProcessing binary, TTS and diarizer.
        .package(url: "https://github.com/FluidInference/FluidAudio.git", exact: "0.18.5", traits: []),
    ],
    targets: [
        .target(name: "AppleSpeechEngine", dependencies: core),
        .target(
            name: "FluidAudioEngine",
            dependencies: core + [.product(name: "FluidAudio", package: "FluidAudio")]
        ),
        .testTarget(name: "AppleSpeechEngineTests", dependencies: ["AppleSpeechEngine"] + core),
        .testTarget(name: "FluidAudioEngineTests", dependencies: ["FluidAudioEngine"] + core),
    ]
)
```

- [ ] **Step 2: Resolve and confirm the binary target is gone**

Run: `swift package --package-path Packages/ZclackEngines resolve && swift package --package-path Packages/ZclackEngines show-dependencies`
Expected: the tree lists `fluidaudio` at `0.18.5`. Then run:
`find Packages/ZclackEngines/.build -name "NemoTextProcessing.xcframework*" | wc -l`
Expected: `0`. If it is not `0`, stop and report: the trait did not apply.

- [ ] **Step 3: Write the failing tests**

`Packages/ZclackEngines/Tests/FluidAudioEngineTests/FluidAudioEngineTests.swift`:
```swift
import Foundation
import Testing
import ZclackAudio
import ZclackCore
@testable import FluidAudioEngine

private let env = ProcessInfo.processInfo.environment
private let integration = env["ZCLACK_INTEGRATION"] == "1"
private let modelRoot = URL(filePath: env["ZCLACK_MODELS"]
    ?? FileManager.default.homeDirectoryForCurrentUser
        .appending(path: "Library/Application Support/zclack-spike").path)

private func repoRoot(_ file: String = #filePath) -> URL {
    var url = URL(filePath: file)
    for _ in 0..<5 { url.deleteLastPathComponent() }
    return url
}

private func fox() throws -> [Float] {
    try AudioFileLoader.loadPipelineSamples(url: repoRoot().appending(path: "Tests/fixtures/smoke/fox.aiff"))
}

@Test func modelPathsFollowFluidAudioLayout() {
    let root = URL(filePath: "/tmp/m")
    #expect(FluidModelFetcher.parakeetDirectory(root).path == "/tmp/m/Models/parakeet-tdt-0.6b-v3-coreml")
    #expect(FluidModelFetcher.vadDirectory(root).path == "/tmp/m/Models/silero-vad-coreml")
}

@Test(.enabled(if: integration))
func parakeetTranscribesSmokeFixture() async throws {
    let recognizer = ParakeetSegmentRecognizer(modelRoot: modelRoot)
    try await recognizer.prepare()
    let text = try await recognizer.transcribe(samples: try fox())
    let wer = WordErrorRate.compute(reference: "The quick brown fox jumps over the lazy dog.", hypothesis: text)
    #expect(wer.rate < 0.2, "transcript: \(text)")
}

@Test(.enabled(if: integration))
func sileroFindsOneUtteranceInPaddedFixture() async throws {
    let silence = [Float](repeating: 0, count: 16_000)
    let samples = silence + (try fox()) + silence + silence
    let detector = SileroUtteranceDetector(modelRoot: modelRoot)
    try await detector.prepare()
    var boundaries: [UtteranceBoundary] = []
    for chunk in AudioChunk.split(samples) { boundaries += try await detector.process(chunk) }
    boundaries += await detector.flush()
    #expect(boundaries.count == 2, "boundaries: \(boundaries)")
    if case .speechStart(let start) = boundaries.first { #expect(start > 0.7 && start < 1.4) }
}

@Test(.enabled(if: integration))
func onsetDetectorFindsSpeechAfterSilence() async throws {
    let samples = [Float](repeating: 0, count: 16_000) + (try fox())
    let onset = try await SpeechOnsetDetector(modelRoot: modelRoot).firstOnset(samples)
    #expect(onset > 0.8 && onset < 1.4, "onset: \(onset)")
}
```

- [ ] **Step 4: Run test to verify it fails**

Run: `swift test --package-path Packages/ZclackEngines --filter modelPathsFollowFluidAudioLayout`
Expected: build FAILS, `cannot find 'FluidModelFetcher' in scope`.

- [ ] **Step 5: Implement the fetcher (dev-only network)**

`Packages/ZclackEngines/Sources/FluidAudioEngine/FluidModelFetcher.swift`:
```swift
import FluidAudio
import Foundation

public enum FluidEngineError: Error, Equatable {
    case notPrepared
}

/// DEV ONLY. Downloads models from Hugging Face for the spike harness.
/// The shipping app never calls this; it bundles or imports models (ADR-004).
public enum FluidModelFetcher {
    public static func parakeetDirectory(_ root: URL) -> URL {
        root.appending(path: "Models/parakeet-tdt-0.6b-v3-coreml")
    }

    public static func vadDirectory(_ root: URL) -> URL {
        root.appending(path: "Models/silero-vad-coreml")
    }

    public static func fetchAll(to root: URL) async throws {
        ModelHub.offlineMode = false
        defer { ModelHub.offlineMode = true }
        _ = try await AsrModels.download(to: parakeetDirectory(root), version: .v3)
        _ = try await VadManager(config: .default, modelDirectory: root)
    }
}
```

- [ ] **Step 6: Implement the Parakeet recognizer**

`Packages/ZclackEngines/Sources/FluidAudioEngine/ParakeetSegmentRecognizer.swift`:
```swift
import FluidAudio
import Foundation
import ZclackCore

/// Pass 2: Parakeet TDT 0.6B v3 (CC-BY-4.0, ADR-005) via FluidAudio. Offline only.
public actor ParakeetSegmentRecognizer: SegmentRecognizer {
    private let modelRoot: URL
    private var manager: AsrManager?

    public init(modelRoot: URL) {
        self.modelRoot = modelRoot
    }

    public func prepare() async throws {
        ModelHub.offlineMode = true
        let models = try await AsrModels.load(from: FluidModelFetcher.parakeetDirectory(modelRoot), version: .v3)
        let manager = AsrManager(config: .default)
        try await manager.loadModels(models)
        self.manager = manager
    }

    public func transcribe(samples: [Float]) async throws -> String {
        guard let manager else { throw FluidEngineError.notPrepared }
        guard samples.count >= AudioChunk.sampleRate / 10 else { return "" }
        var state = TdtDecoderState.make(decoderLayers: await manager.decoderLayerCount)
        let result = try await manager.transcribe(samples, decoderState: &state)
        return result.text
    }
}
```

- [ ] **Step 7: Implement the Silero detector**

`Packages/ZclackEngines/Sources/FluidAudioEngine/SileroUtteranceDetector.swift`:
```swift
import FluidAudio
import Foundation
import ZclackCore

/// Streaming Silero VAD (via FluidAudio). Emits start/end with hysteresis.
public actor SileroUtteranceDetector: UtteranceDetector {
    private let modelRoot: URL
    private let segmentation: VadSegmentationConfig
    private var manager: VadManager?
    private var state = VadStreamState.initial()
    private var pending: [Float] = []

    public init(modelRoot: URL, minSilence: TimeInterval = 0.5) {
        self.modelRoot = modelRoot
        var config = VadSegmentationConfig.default
        config.minSilenceDuration = minSilence
        self.segmentation = config
    }

    public func prepare() async throws {
        ModelHub.offlineMode = true
        manager = try await VadManager(config: .default, modelDirectory: modelRoot)
    }

    public func process(_ chunk: AudioChunk) async throws -> [UtteranceBoundary] {
        guard let manager else { throw FluidEngineError.notPrepared }
        pending.append(contentsOf: chunk.samples)
        var boundaries: [UtteranceBoundary] = []
        while pending.count >= VadManager.chunkSize {
            let window = Array(pending.prefix(VadManager.chunkSize))
            pending.removeFirst(VadManager.chunkSize)
            let result = try await manager.processStreamingChunk(
                window, state: state, config: segmentation, returnSeconds: true, timeResolution: 2)
            state = result.state
            if let event = result.event {
                let time = event.time ?? Double(event.sampleIndex) / Double(AudioChunk.sampleRate)
                switch event.kind {
                case .speechStart: boundaries.append(.speechStart(time))
                case .speechEnd: boundaries.append(.speechEnd(time))
                }
            }
        }
        return boundaries
    }

    public func flush() async -> [UtteranceBoundary] {
        guard state.triggered else { return [] }
        return [.speechEnd(Double(state.processedSamples) / Double(AudioChunk.sampleRate))]
    }
}
```
If `switch event.kind` fails to compile because `VadStreamEvent.Kind` has more cases, add `@unknown default: break` (or `default: break`).

- [ ] **Step 8: Implement the onset detector (harness reference)**

`Packages/ZclackEngines/Sources/FluidAudioEngine/SpeechOnsetDetector.swift`:
```swift
import FluidAudio
import Foundation

/// Offline Silero pass used by the harness as the reference "speech onset" for every pipeline.
public actor SpeechOnsetDetector {
    private let modelRoot: URL
    private var manager: VadManager?

    public init(modelRoot: URL) {
        self.modelRoot = modelRoot
    }

    public func firstOnset(_ samples: [Float]) async throws -> TimeInterval {
        if manager == nil {
            ModelHub.offlineMode = true
            manager = try await VadManager(config: .default, modelDirectory: modelRoot)
        }
        var config = VadSegmentationConfig.default
        config.speechPadding = 0
        let segments = try await manager!.segmentSpeech(samples, config: config)
        return segments.first?.startTime ?? 0
    }
}
```

- [ ] **Step 9: Run unit tests**

Run: `swift test --package-path Packages/ZclackEngines`
Expected: `modelPathsFollowFluidAudioLayout` passes; integration tests skipped.

- [ ] **Step 10: Commit**

```bash
git add Packages/ZclackEngines
git commit -m "feat(engines): add Parakeet pass-2 recognizer and Silero VAD via FluidAudio"
```

The integration tests run in Task 13, after models are fetched.

---

### Task 11: WhisperKitEngine (pipeline C)

**Files:**
- Modify: `Packages/ZclackEngines/Package.swift`
- Create: `Packages/ZclackEngines/Sources/WhisperKitEngine/WhisperModelFetcher.swift`
- Create: `Packages/ZclackEngines/Sources/WhisperKitEngine/WhisperLocalAgreementRecognizer.swift`
- Test: `Packages/ZclackEngines/Tests/WhisperKitEngineTests/WhisperKitEngineTests.swift`

API reference (verified in argmax-oss-swift 1.1.1 source): package URL `https://github.com/argmaxinc/argmax-oss-swift.git`, product `WhisperKit` (its library target has no third-party deps). `WhisperKit.download(variant:downloadBase:) -> URL`, `WhisperKitConfig(modelFolder:tokenizerFolder:verbose:prewarm:load:download:)`, `WhisperKit(_ config:)`, `transcribe(audioArray:decodeOptions:) -> [TranscriptionResult]`, `TranscriptionResult.segments[].words?[]` with `word`, `start`, `end` (Float seconds), `DecodingOptions(language:temperatureFallbackCount:usePrefillPrompt:skipSpecialTokens:wordTimestamps:)`.

- [ ] **Step 1: Add WhisperKit to the manifest**

In `Packages/ZclackEngines/Package.swift`:

Add to `products`:
```swift
        .library(name: "WhisperKitEngine", targets: ["WhisperKitEngine"]),
```
Add to `dependencies`:
```swift
        // MIT.
        .package(url: "https://github.com/argmaxinc/argmax-oss-swift.git", exact: "1.1.1"),
```
Add to `targets`:
```swift
        .target(
            name: "WhisperKitEngine",
            dependencies: core + [.product(name: "WhisperKit", package: "argmax-oss-swift")]
        ),
        .testTarget(name: "WhisperKitEngineTests", dependencies: ["WhisperKitEngine"] + core),
```

- [ ] **Step 2: Resolve and check the dependency graph**

Run: `swift package --package-path Packages/ZclackEngines resolve && swift package --package-path Packages/ZclackEngines show-dependencies`
Expected: `argmax-oss-swift` at `1.1.1` and `swift-argument-parser` (pulled for its CLI target only). No `vapor`. Record every package listed in Task 12.

- [ ] **Step 3: Write the failing tests**

`Packages/ZclackEngines/Tests/WhisperKitEngineTests/WhisperKitEngineTests.swift`:
```swift
import Foundation
import Testing
import ZclackAudio
import ZclackCore
@testable import WhisperKitEngine

private let env = ProcessInfo.processInfo.environment
private let integration = env["ZCLACK_INTEGRATION"] == "1" && env["ZCLACK_WHISPER_MODEL"] != nil

private func repoRoot(_ file: String = #filePath) -> URL {
    var url = URL(filePath: file)
    for _ in 0..<5 { url.deleteLastPathComponent() }
    return url
}

@Test func runWithoutPrepareThrows() async {
    let recognizer = WhisperLocalAgreementRecognizer(modelFolder: URL(filePath: "/nonexistent"), tokenizerFolder: nil)
    await #expect(throws: WhisperEngineError.notPrepared) {
        try await recognizer.run(audio: .of([])) { _ in }
    }
}

@Test(.enabled(if: integration))
func whisperTranscribesSmokeFixture() async throws {
    let samples = try AudioFileLoader.loadPipelineSamples(url: repoRoot().appending(path: "Tests/fixtures/smoke/fox.aiff"))
    let recognizer = WhisperLocalAgreementRecognizer(
        modelFolder: URL(filePath: env["ZCLACK_WHISPER_MODEL"]!),
        tokenizerFolder: env["ZCLACK_WHISPER_TOKENIZERS"].map { URL(filePath: $0) })
    try await recognizer.prepare()
    let recorder = EventRecorder()
    try await recognizer.run(audio: .of(AudioChunk.split(samples))) { recorder.record($0) }
    let text = Transcript.final(from: recorder.events)
    let wer = WordErrorRate.compute(reference: "The quick brown fox jumps over the lazy dog.", hypothesis: text)
    #expect(wer.rate < 0.2, "transcript: \(text)")
}
```

- [ ] **Step 4: Run test to verify it fails**

Run: `swift test --package-path Packages/ZclackEngines --filter runWithoutPrepareThrows`
Expected: build FAILS, `cannot find 'WhisperLocalAgreementRecognizer' in scope`.

- [ ] **Step 5: Implement the fetcher (dev-only network)**

`Packages/ZclackEngines/Sources/WhisperKitEngine/WhisperModelFetcher.swift`:
```swift
import Foundation
@preconcurrency import WhisperKit

/// DEV ONLY. Downloads a WhisperKit CoreML model and caches its tokenizer for offline use.
public enum WhisperModelFetcher {
    public static func fetch(variant: String, downloadBase: URL, tokenizerFolder: URL) async throws -> URL {
        let folder = try await WhisperKit.download(variant: variant, downloadBase: downloadBase)
        // Loading once while online caches the tokenizer into tokenizerFolder.
        _ = try await WhisperKit(WhisperKitConfig(
            modelFolder: folder.path,
            tokenizerFolder: tokenizerFolder,
            verbose: false,
            load: true,
            download: false
        ))
        return folder
    }
}
```

- [ ] **Step 6: Implement the LocalAgreement streaming recognizer**

`Packages/ZclackEngines/Sources/WhisperKitEngine/WhisperLocalAgreementRecognizer.swift`:
```swift
import Foundation
@preconcurrency import WhisperKit
import ZclackCore

public enum WhisperEngineError: Error, Equatable {
    case notPrepared
}

/// Pipeline C: re-decode a growing buffer every `stepSeconds` and confirm text with LocalAgreement-2.
/// One `run` at a time per instance.
public final class WhisperLocalAgreementRecognizer: StreamingRecognizer, @unchecked Sendable {
    private let modelFolder: URL
    private let tokenizerFolder: URL?
    private let stepSeconds: TimeInterval
    private let maxBufferSeconds: TimeInterval
    private let options = DecodingOptions(
        language: "en",
        temperatureFallbackCount: 0,
        usePrefillPrompt: true,
        skipSpecialTokens: true,
        wordTimestamps: true
    )
    private var pipe: WhisperKit?

    public init(modelFolder: URL, tokenizerFolder: URL?, stepSeconds: TimeInterval = 1.0, maxBufferSeconds: TimeInterval = 15) {
        self.modelFolder = modelFolder
        self.tokenizerFolder = tokenizerFolder
        self.stepSeconds = stepSeconds
        self.maxBufferSeconds = maxBufferSeconds
    }

    public func prepare() async throws {
        pipe = try await WhisperKit(WhisperKitConfig(
            modelFolder: modelFolder.path,
            tokenizerFolder: tokenizerFolder,
            verbose: false,
            prewarm: true,
            load: true,
            download: false
        ))
    }

    public func run(audio: AsyncStream<AudioChunk>, emit: @escaping @Sendable (RecognitionEvent) -> Void) async throws {
        guard let pipe else { throw WhisperEngineError.notPrepared }
        var buffer: [Float] = []
        var bufferStart: TimeInterval = 0
        var lastDecodeEnd: TimeInterval = 0
        var agreement = LocalAgreement()

        func confirm(_ words: [TimedWord]) {
            guard let first = words.first, let last = words.last else { return }
            emit(.confirmed(text: words.joinedText, span: TimeSpan(start: first.span.start, end: last.span.end)))
        }

        for await chunk in audio {
            buffer.append(contentsOf: chunk.samples)
            let audioEnd = chunk.endTime
            guard audioEnd - lastDecodeEnd >= stepSeconds else { continue }
            lastDecodeEnd = audioEnd

            let words = try await decode(pipe, buffer, offset: bufferStart)
            if !words.isEmpty { emit(.hypothesis(text: words.joinedText, audioEnd: audioEnd)) }
            confirm(agreement.insert(words))

            if audioEnd - bufferStart > maxBufferSeconds {
                if agreement.committedEnd <= bufferStart { confirm(agreement.flush()) }
                let cut = max(bufferStart, agreement.committedEnd)
                let drop = min(buffer.count, Int(((cut - bufferStart) * Double(AudioChunk.sampleRate)).rounded()))
                buffer.removeFirst(drop)
                bufferStart += Double(drop) / Double(AudioChunk.sampleRate)
            }
        }
        if !buffer.isEmpty {
            confirm(agreement.insert(try await decode(pipe, buffer, offset: bufferStart)))
        }
        confirm(agreement.flush())
    }

    private func decode(_ pipe: WhisperKit, _ samples: [Float], offset: TimeInterval) async throws -> [TimedWord] {
        let results = try await pipe.transcribe(audioArray: samples, decodeOptions: options)
        return results.flatMap(\.segments).flatMap { $0.words ?? [] }.compactMap { word in
            let text = word.word.trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty else { return nil }
            return TimedWord(text: text, span: TimeSpan(start: offset + Double(word.start), end: offset + Double(word.end)))
        }
    }
}
```

- [ ] **Step 7: Run unit tests**

Run: `swift test --package-path Packages/ZclackEngines`
Expected: `runWithoutPrepareThrows` passes; integration tests skipped.

- [ ] **Step 8: Commit**

```bash
git add Packages/ZclackEngines
git commit -m "feat(engines): add WhisperKit recognizer with LocalAgreement-2 confirmation"
```

---

### Task 12: License verification and register

**Files:**
- Modify: `THIRD_PARTY_LICENSES.md`
- Modify: `DECISIONS.md`

- [ ] **Step 1: Read each code license from the resolved checkouts**

Run:
```bash
C=Packages/ZclackEngines/.build/checkouts
for d in "$C"/*; do echo "== $(basename "$d")"; head -3 "$d"/LICENSE* 2>/dev/null; done
ls "$C"/FluidAudio/ThirdPartyLicenses
cat "$C"/FluidAudio/ThirdPartyLicenses/fastcluster-LICENSE.md
```
Expected: FluidAudio = Apache-2.0, argmax-oss-swift = MIT, swift-argument-parser = Apache-2.0, fastcluster = BSD-2-Clause. If any checkout shows a license not in {MIT, Apache-2.0, BSD-2/3, ISC, zlib}, stop and ask the owner.

- [ ] **Step 2: Read each model card**

Open each in the in-app browser (or `curl -sL`) and note the declared license and any extra terms:
- `https://huggingface.co/nvidia/parakeet-tdt-0.6b-v3` (upstream weights)
- `https://huggingface.co/FluidInference/parakeet-tdt-0.6b-v3-coreml`
- `https://huggingface.co/FluidInference/silero-vad-coreml` and upstream `https://github.com/snakers4/silero-vad/blob/master/LICENSE`
- `https://huggingface.co/argmaxinc/whisperkit-coreml` and upstream `https://github.com/openai/whisper/blob/main/LICENSE`
- `https://www.openslr.org/12` (LibriSpeech, test data only)

Expected: Parakeet CC-BY-4.0 (approved, ADR-005); Silero MIT; Whisper MIT; LibriSpeech CC-BY-4.0 (dev-only). If a card declares anything else (custom terms, non-commercial), stop and summarize the terms for the owner.

- [ ] **Step 3: Write the register**

Replace the table body in `THIRD_PARTY_LICENSES.md` with rows for every item verified in Steps 1–2. Use this format, filling in what you actually read:
```markdown
| Component | Version | Source | License | Ships in app? | Verified |
|---|---|---|---|---|---|
| FluidAudio | 0.18.5 | https://github.com/FluidInference/FluidAudio | Apache-2.0 | Spike only (candidate) | 2026-11-29 |
| fastcluster (via FluidAudio FastClusterWrapper) | bundled in FluidAudio 0.18.5 | https://github.com/fastcluster/fastcluster | BSD-2-Clause | Spike only (candidate) | 2026-11-29 |
| WhisperKit (argmax-oss-swift) | 1.1.1 | https://github.com/argmaxinc/argmax-oss-swift | MIT | Spike only (candidate) | 2026-11-29 |
| swift-argument-parser | <resolved version> | https://github.com/apple/swift-argument-parser | Apache-2.0 | No (WhisperKit CLI target only) | 2026-11-29 |
| Parakeet TDT 0.6B v3 weights (CoreML conversion by FluidInference) | HF main @ <commit> | https://huggingface.co/nvidia/parakeet-tdt-0.6b-v3 | CC-BY-4.0 (ADR-005) | Spike only (candidate) | 2026-11-29 |
| Silero VAD weights (CoreML conversion by FluidInference) | HF main @ <commit> | https://github.com/snakers4/silero-vad | MIT | Spike only (candidate) | 2026-11-29 |
| Whisper weights (CoreML conversion by Argmax) | HF main @ <commit> | https://github.com/openai/whisper | MIT | Spike only (candidate) | 2026-11-29 |
| LibriSpeech test-clean (50 utterances) | openslr 12 | https://www.openslr.org/12 | CC-BY-4.0 | No (dev test data, not committed) | 2026-11-29 |
```
Replace `<resolved version>` with the version from `Packages/ZclackEngines/Package.resolved` and `<commit>` with the HF commit hash shown on each model's "Files" page. Delete the "_No third-party components adopted yet_" line. Add below the table:
```markdown
### Attribution

Parakeet TDT 0.6B v3 by NVIDIA, licensed under CC BY 4.0 (https://creativecommons.org/licenses/by/4.0/).
Converted to CoreML by FluidInference. zclack does not modify the weights.
```

- [ ] **Step 4: Log the FluidAudio networking finding**

Append to `DECISIONS.md`:
```markdown

## ADR-007: FluidAudio contains model-download networking code
- **Date:** 2026-11-29
- **Status:** Open (resolve before shipping)
- **Context:** FluidAudio includes a Hugging Face downloader built on `URLSession`. The spec's CI check requires the shipped binary to reference no `URLSession` symbols. FluidAudio offers `ModelHub.offlineMode = true`, which makes every download path throw.
- **Decision (spike):** Use FluidAudio 0.18.5 with `traits: []` (drops the prebuilt NemoTextProcessing binary, TTS and diarization) and `offlineMode = true` at load time. Downloads happen only in the dev-only `fetch-models` command.
- **Options before shipping:** (a) keep FluidAudio and change the CI check to "no network entitlement + App Sandbox + offlineMode set at startup"; (b) vendor only the Apache-2.0 ASR/VAD sources we use, without the downloader, keeping FluidAudio's LICENSE and NOTICE.
- **Consequences:** Must be decided when the spike recommends a stack that includes FluidAudio.
```

- [ ] **Step 5: Commit**

```bash
git add THIRD_PARTY_LICENSES.md DECISIONS.md
git commit -m "docs: record verified licenses for spike dependencies and models"
```

---

### Task 13: Spike CLI skeleton, model fetch, Apple asset install

**Files:**
- Create: `Tools/spike/Package.swift`
- Create: `Tools/spike/Info.plist`
- Create: `Tools/spike/Sources/zclack-spike/main.swift`
- Create: `Tools/spike/Sources/zclack-spike/Paths.swift`
- Create: `Tools/spike/Sources/zclack-spike/ModelManifest.swift`
- Create: `Tools/spike/Sources/zclack-spike/Pipelines.swift`
- Create: `Tools/spike/Sources/zclack-spike/Setup.swift`

The spike is a dev tool, compiled in Swift 5 language mode to avoid strict-concurrency friction with Mach/rusage APIs. Production code stays Swift 6.

- [ ] **Step 1: Manifest and Info.plist**

`Tools/spike/Package.swift`:
```swift
// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "ZclackSpike",
    platforms: [.macOS(.v26)],
    dependencies: [
        .package(path: "../../Packages/ZclackCore"),
        .package(path: "../../Packages/ZclackEngines"),
    ],
    targets: [
        .executableTarget(
            name: "zclack-spike",
            dependencies: [
                .product(name: "ZclackCore", package: "ZclackCore"),
                .product(name: "ZclackAudio", package: "ZclackCore"),
                .product(name: "AppleSpeechEngine", package: "ZclackEngines"),
                .product(name: "FluidAudioEngine", package: "ZclackEngines"),
                .product(name: "WhisperKitEngine", package: "ZclackEngines"),
            ],
            linkerSettings: [
                .unsafeFlags(["-Xlinker", "-sectcreate", "-Xlinker", "__TEXT",
                              "-Xlinker", "__info_plist", "-Xlinker", "Info.plist"]),
            ]
        ),
    ],
    swiftLanguageModes: [.v5]
)
```

`Tools/spike/Info.plist`:
```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key>
    <string>dev.zclack.spike</string>
    <key>CFBundleName</key>
    <string>zclack-spike</string>
    <key>NSMicrophoneUsageDescription</key>
    <string>zclack-spike records your voice locally to evaluate on-device speech recognition.</string>
    <key>NSSpeechRecognitionUsageDescription</key>
    <string>zclack-spike runs on-device speech recognition for evaluation.</string>
</dict>
</plist>
```
The `-sectcreate` path is relative to the package directory, so always build with `--package-path Tools/spike` from the repo root. If the linker reports it cannot open `Info.plist`, change the flag's last argument to the absolute path `/Users/chaz80hd/github.com/chaz8081/zeroclack/Tools/spike/Info.plist`.

- [ ] **Step 2: Paths and model manifest**

`Tools/spike/Sources/zclack-spike/Paths.swift`:
```swift
import Foundation

enum Paths {
    /// Tools/spike/Sources/zclack-spike/Paths.swift -> repo root.
    static let repoRoot: URL = {
        var url = URL(filePath: #filePath)
        for _ in 0..<5 { url.deleteLastPathComponent() }
        return url
    }()
    static let modelsRoot = FileManager.default.homeDirectoryForCurrentUser
        .appending(path: "Library/Application Support/zclack-spike")
    static let fixtures = repoRoot.appending(path: "Tests/fixtures")
    static let results = repoRoot.appending(path: "docs/spike/results")
    static let report = repoRoot.appending(path: "docs/spike/report.md")
}

enum SpikeError: Error, CustomStringConvertible {
    case micDenied
    case missingManifest
    case unknownPipeline(String)

    var description: String {
        switch self {
        case .micDenied: "Microphone permission denied. Allow it for your terminal app in System Settings > Privacy & Security > Microphone."
        case .missingManifest: "Model manifest missing. Run: zclack-spike fetch-models"
        case .unknownPipeline(let name): "Unknown pipeline '\(name)'. Use A, B, C, C-small or all."
        }
    }
}
```

`Tools/spike/Sources/zclack-spike/ModelManifest.swift`:
```swift
import Foundation

struct ModelManifest: Codable {
    var parakeet: String
    var vad: String
    var whisperTurbo: String
    var whisperSmall: String
    var whisperTokenizers: String

    static var url: URL { Paths.modelsRoot.appending(path: "models.json") }

    static func load() throws -> ModelManifest {
        guard let data = try? Data(contentsOf: url) else { throw SpikeError.missingManifest }
        return try JSONDecoder().decode(ModelManifest.self, from: data)
    }

    func save() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(self).write(to: Self.url)
    }
}
```

- [ ] **Step 3: Pipeline factory**

`Tools/spike/Sources/zclack-spike/Pipelines.swift`:
```swift
import AppleSpeechEngine
import FluidAudioEngine
import Foundation
import WhisperKitEngine
import ZclackCore

enum PipelineID: String, CaseIterable {
    case A, B, C
    case cSmall = "C-small"

    static func parse(_ value: String) throws -> [PipelineID] {
        if value == "all" { return allCases }
        return try value.split(separator: ",").map { name in
            guard let id = PipelineID(rawValue: String(name)) else { throw SpikeError.unknownPipeline(String(name)) }
            return id
        }
    }
}

func makePipeline(_ id: PipelineID) throws -> any StreamingRecognizer {
    switch id {
    case .A:
        return AppleStreamingRecognizer()
    case .B:
        return TwoPassPipeline(
            pass1: AppleStreamingRecognizer(),
            detector: SileroUtteranceDetector(modelRoot: Paths.modelsRoot),
            pass2: ParakeetSegmentRecognizer(modelRoot: Paths.modelsRoot)
        )
    case .C, .cSmall:
        let manifest = try ModelManifest.load()
        return WhisperLocalAgreementRecognizer(
            modelFolder: URL(filePath: id == .C ? manifest.whisperTurbo : manifest.whisperSmall),
            tokenizerFolder: URL(filePath: manifest.whisperTokenizers)
        )
    }
}

/// On-disk size of third-party models. nil = OS-managed (Apple assets).
func modelSizeMB(_ id: PipelineID) -> Double? {
    guard let manifest = try? ModelManifest.load() else { return nil }
    switch id {
    case .A: return nil
    case .B: return directorySizeMB(manifest.parakeet) + directorySizeMB(manifest.vad)
    case .C: return directorySizeMB(manifest.whisperTurbo)
    case .cSmall: return directorySizeMB(manifest.whisperSmall)
    }
}

func directorySizeMB(_ path: String) -> Double {
    let url = URL(filePath: path)
    guard let walker = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.totalFileAllocatedSizeKey]) else { return 0 }
    var bytes = 0
    for case let file as URL in walker {
        bytes += (try? file.resourceValues(forKeys: [.totalFileAllocatedSizeKey]).totalFileAllocatedSize) ?? 0
    }
    return Double(bytes) / 1_048_576
}
```

- [ ] **Step 4: Setup commands**

`Tools/spike/Sources/zclack-spike/Setup.swift`:
```swift
import AppleSpeechEngine
import FluidAudioEngine
import Foundation
import WhisperKitEngine

/// DEV ONLY: downloads third-party models from Hugging Face.
func fetchModels() async throws {
    print("DEV ONLY: downloading models from Hugging Face into \(Paths.modelsRoot.path)")
    try FileManager.default.createDirectory(at: Paths.modelsRoot, withIntermediateDirectories: true)
    try await FluidModelFetcher.fetchAll(to: Paths.modelsRoot)
    let whisperBase = Paths.modelsRoot.appending(path: "whisperkit")
    let tokenizers = Paths.modelsRoot.appending(path: "whisperkit-tokenizers")
    let turbo = try await WhisperModelFetcher.fetch(variant: "large-v3-v20240930_turbo", downloadBase: whisperBase, tokenizerFolder: tokenizers)
    let small = try await WhisperModelFetcher.fetch(variant: "small.en", downloadBase: whisperBase, tokenizerFolder: tokenizers)
    try ModelManifest(
        parakeet: FluidModelFetcher.parakeetDirectory(Paths.modelsRoot).path,
        vad: FluidModelFetcher.vadDirectory(Paths.modelsRoot).path,
        whisperTurbo: turbo.path,
        whisperSmall: small.path,
        whisperTokenizers: tokenizers.path
    ).save()
    print("Saved \(ModelManifest.url.path)")
}

/// Asks before letting macOS download Apple's speech model.
func installAppleAssets() async throws {
    let recognizer = AppleStreamingRecognizer()
    print("Apple speech asset status: \(await recognizer.assetStatus())")
    print("macOS will download the en-US speech model from Apple. zclack-spike itself makes no network request. Continue? [y/N]")
    guard readLine()?.lowercased() == "y" else {
        print("Skipped.")
        return
    }
    try await recognizer.installAssets()
    print("Status now: \(await recognizer.assetStatus())")
}
```

- [ ] **Step 5: Entry point (other commands are added in later tasks)**

`Tools/spike/Sources/zclack-spike/main.swift`:
```swift
import Foundation

let usage = """
usage: zclack-spike <command> [options]
  fetch-models                       DEV ONLY: download models (network)
  install-apple-assets               ask macOS to install Apple speech assets (asks first)
  record [--set dictation]           guided recording of fixture prompts
  run [--pipeline A|B|C|C-small|all] [--set dictation|librispeech] [--limit N] [--fast] [--watch NAME]...
  live [--pipeline B]                live mic transcription in the terminal
  report                             regenerate the results table in docs/spike/report.md
"""

let args = Array(CommandLine.arguments.dropFirst())

func option(_ name: String) -> String? {
    guard let index = args.firstIndex(of: name), index + 1 < args.count else { return nil }
    return args[index + 1]
}

func options(_ name: String) -> [String] {
    args.indices.filter { args[$0] == name && $0 + 1 < args.count }.map { args[$0 + 1] }
}

do {
    switch args.first {
    case "fetch-models": try await fetchModels()
    case "install-apple-assets": try await installAppleAssets()
    default: print(usage)
    }
} catch {
    FileHandle.standardError.write(Data("error: \(error)\n".utf8))
    exit(1)
}
```

- [ ] **Step 6: Build**

Run: `swift build --package-path Tools/spike`
Expected: `Build complete!`. The first build compiles FluidAudio and WhisperKit and can take several minutes.

- [ ] **Step 7: Install Apple speech assets (owner consent)**

Run in the owner's terminal (the command waits for keyboard input):
```bash
swift run --package-path Tools/spike zclack-spike install-apple-assets
```
Expected: the owner types `y`; final line reads `Status now: installed`.

- [ ] **Step 8: Fetch models (dev-only network)**

Run: `swift run --package-path Tools/spike zclack-spike fetch-models`
Expected: last line `Saved .../zclack-spike/models.json`. Then:
`cat ~/Library/Application\ Support/zclack-spike/models.json && ls ~/Library/Application\ Support/zclack-spike/Models`
Expected: five paths; `Models` contains `parakeet-tdt-0.6b-v3-coreml` and `silero-vad-coreml`.
If WhisperKit reports "Multiple models found" or "No models found" for a variant, run `curl -s https://huggingface.co/api/models/argmaxinc/whisperkit-coreml | python3 -I -c "import json,sys; print('\n'.join(s['rfilename'].split('/')[0] for s in json.load(sys.stdin)['siblings'] if s['rfilename'].endswith('config.json')))"` to list folder names, then change the variant string in `Setup.swift` to a unique suffix of the right folder.

- [ ] **Step 9: Run all engine integration tests**

Run:
```bash
M="$HOME/Library/Application Support/zclack-spike"
ZCLACK_INTEGRATION=1 \
ZCLACK_WHISPER_MODEL="$(python3 -I -c "import json;print(json.load(open('$M/models.json'))['whisperSmall'])")" \
ZCLACK_WHISPER_TOKENIZERS="$M/whisperkit-tokenizers" \
swift test --package-path Packages/ZclackEngines
```
Expected: all tests pass, including Apple, Parakeet, Silero, onset and Whisper smoke tests. Fix any failure before continuing.

- [ ] **Step 10: Commit**

```bash
git add Tools/spike
git commit -m "feat(spike): add CLI skeleton with model fetch and Apple asset install"
```

---

### Task 14: Fixtures (prompt sheet, guided recorder, LibriSpeech fetcher)

**Files:**
- Create: `Tests/fixtures/dictation/prompts.json`
- Create: `Tools/spike/Sources/zclack-spike/Fixtures.swift`
- Create: `Tools/spike/Sources/zclack-spike/Record.swift`
- Create: `Tools/spike/scripts/fetch-librispeech.sh`
- Create: `Tools/spike/scripts/make_librispeech_manifest.py`
- Modify: `Tools/spike/Sources/zclack-spike/main.swift`

- [ ] **Step 1: Prompt sheet**

`Tests/fixtures/dictation/prompts.json`:
```json
[
  {"id": "d01", "condition": "quiet", "text": "Hi Sam, thanks for sending the draft over. I'll take a look this afternoon and get back to you by Friday."},
  {"id": "d02", "condition": "quiet", "text": "Can we move our one on one to Thursday at 3:30? Something came up on Wednesday."},
  {"id": "d03", "condition": "quiet", "text": "The quarterly numbers look good overall, but revenue in the Northeast region dropped about 12 percent."},
  {"id": "d04", "condition": "quiet", "text": "Please remember to bring your laptop charger, a notebook, and the signed consent form."},
  {"id": "d05", "condition": "quiet", "text": "I think the bug is in the authentication middleware. The token expiry check compares the wrong timestamps."},
  {"id": "d06", "condition": "quiet", "text": "Let's refactor the parser into smaller functions and add unit tests before we touch the merge logic."},
  {"id": "d07", "condition": "quiet", "text": "Run git rebase on the main branch, then push with force with lease once the tests pass."},
  {"id": "d08", "condition": "quiet", "text": "The API returns a 404 when the user ID is missing, but it should return a 400 with a clear error message."},
  {"id": "d09", "condition": "quiet", "text": "My flight lands at 6:45 PM on December 18th, so I can meet you at the hotel around 8."},
  {"id": "d10", "condition": "quiet", "text": "The total comes to 2,450 dollars, including tax and a 15 percent tip for the catering staff."},
  {"id": "d11", "condition": "quiet", "text": "Call Dr. Patel's office at extension 4417 and ask whether the appointment can move to next Tuesday."},
  {"id": "d12", "condition": "quiet", "text": "Order three boxes of printer paper, two packs of blue pens, and one large whiteboard eraser."},
  {"id": "d13", "condition": "quiet", "text": "Maria and Kenji will lead the design review, and Oluwaseun will take notes for the team."},
  {"id": "d14", "condition": "quiet", "text": "We visited Reykjavik, Copenhagen, and Tallinn last summer, and Tallinn was easily my favorite."},
  {"id": "d15", "condition": "quiet", "text": "I don't think we should ship this release until the memory leak is fixed. It's not ready yet."},
  {"id": "d16", "condition": "quiet", "text": "Never store passwords in plain text. Always hash them with a slow algorithm like bcrypt or Argon2."},
  {"id": "d17", "condition": "quiet", "text": "Quick reminder that the office is closed on Monday, and the parking garage will reopen on Wednesday morning."},
  {"id": "d18", "condition": "quiet", "text": "The new model runs entirely on device, uses the neural engine, and never sends audio to the cloud."},
  {"id": "d19", "condition": "quiet", "text": "Honestly, I wasn't sure about the color at first, but now I really like how the living room turned out."},
  {"id": "d20", "condition": "quiet", "text": "Add milk, eggs, spinach, two avocados, and a loaf of sourdough bread to the shopping list."},
  {"id": "d21", "condition": "noise", "text": "Hey, just checking in to see if you made it home okay. Text me when you get a chance."},
  {"id": "d22", "condition": "noise", "text": "The meeting notes are in the shared folder under Planning, then 2027, then Q1 roadmap."},
  {"id": "d23", "condition": "noise", "text": "Set the thermostat to 68 degrees at night and 72 degrees during the day while we're away."},
  {"id": "d24", "condition": "noise", "text": "I'm running about ten minutes late because of traffic on the bridge. Start without me."},
  {"id": "d25", "condition": "noise", "text": "Could you review my pull request when you get a moment? It's the one that adds offline model loading."}
]
```

- [ ] **Step 2: Fixture loader**

`Tools/spike/Sources/zclack-spike/Fixtures.swift`:
```swift
import Foundation

struct FixtureItem: Codable {
    let id: String
    let audio: String
    let reference: String
}

struct Prompt: Codable {
    let id: String
    let condition: String
    let text: String
}

struct FixtureSet {
    let name: String
    let directory: URL
    let items: [FixtureItem]

    static func load(_ name: String) throws -> FixtureSet {
        let directory = Paths.fixtures.appending(path: name)
        let data = try Data(contentsOf: directory.appending(path: "manifest.json"))
        return FixtureSet(name: name, directory: directory, items: try JSONDecoder().decode([FixtureItem].self, from: data))
    }

    func audioURL(_ item: FixtureItem) -> URL { directory.appending(path: item.audio) }
}

func writeManifest(_ items: [FixtureItem], to directory: URL) throws {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    try encoder.encode(items).write(to: directory.appending(path: "manifest.json"))
}
```

- [ ] **Step 3: Guided recorder**

`Tools/spike/Sources/zclack-spike/Record.swift`:
```swift
import Foundation
import ZclackAudio

/// Walks through prompts.json, recording each prompt to <id>.wav. Resumable.
func record(setName: String) async throws {
    guard await MicrophoneSource.requestPermission() else { throw SpikeError.micDenied }
    let directory = Paths.fixtures.appending(path: setName)
    let prompts = try JSONDecoder().decode([Prompt].self, from: Data(contentsOf: directory.appending(path: "prompts.json")))
    var manifest = (try? FixtureSet.load(setName).items) ?? []

    for prompt in prompts where !manifest.contains(where: { $0.id == prompt.id }) {
        let hint = prompt.condition == "noise" ? "  (play music or run a fan in the background)" : ""
        print("\n[\(prompt.id)]\(hint) Read this aloud naturally:\n\n  \(prompt.text)\n")
        print("Press Enter to start recording, or type q then Enter to quit.")
        if readLine() == "q" { break }

        let mic = MicrophoneSource()
        let stream = try mic.start()
        let collector = Task.detached { () -> [Float] in
            var all: [Float] = []
            for await chunk in stream { all += chunk.samples }
            return all
        }
        print("● Recording… press Enter to stop.")
        _ = readLine()
        mic.stop()
        let samples = await collector.value

        let file = "\(prompt.id).wav"
        try AudioFileLoader.writeWAV(samples: samples, to: directory.appending(path: file))
        manifest.append(FixtureItem(id: prompt.id, audio: file, reference: prompt.text))
        try writeManifest(manifest, to: directory)
        print(String(format: "Saved %@ (%.1f s)", file, Double(samples.count) / 16_000))
    }
}
```

- [ ] **Step 4: Wire the command**

In `Tools/spike/Sources/zclack-spike/main.swift`, add inside the `switch` before `default:`:
```swift
    case "record": try await record(setName: option("--set") ?? "dictation")
```

- [ ] **Step 5: LibriSpeech fetcher (dev-only network)**

`Tools/spike/scripts/fetch-librispeech.sh`:
```bash
#!/usr/bin/env bash
# DEV ONLY: fetches LibriSpeech test-clean (CC-BY-4.0, ~350 MB) and keeps N utterances.
# Output goes to Tests/fixtures/librispeech (gitignored). Never committed, never shipped.
set -euo pipefail
REPO_ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
OUT="$REPO_ROOT/Tests/fixtures/librispeech"
COUNT="${1:-50}"
WORK="$(mktemp -d /tmp/zclack-librispeech.XXXXXX)"
trap 'rm -rf "$WORK"' EXIT

curl -fL --retry 3 -o "$WORK/test-clean.tar.gz" https://www.openslr.org/resources/12/test-clean.tar.gz
mkdir -p "$WORK/extract" "$OUT"
tar -xzf "$WORK/test-clean.tar.gz" -C "$WORK/extract"
python3 -I "$REPO_ROOT/Tools/spike/scripts/make_librispeech_manifest.py" \
  "$WORK/extract/LibriSpeech/test-clean" "$OUT" "$COUNT"
```

`Tools/spike/scripts/make_librispeech_manifest.py`:
```python
"""Pick evenly spaced LibriSpeech utterances, convert to 16 kHz WAV, write manifest.json."""
import json
import subprocess
import sys
from pathlib import Path

src, out, count = Path(sys.argv[1]), Path(sys.argv[2]), int(sys.argv[3])
utterances = []
for transcript in sorted(src.rglob("*.trans.txt")):
    for line in transcript.read_text().splitlines():
        uid, text = line.split(" ", 1)
        utterances.append((uid, text, transcript.parent / f"{uid}.flac"))

step = max(1, len(utterances) // count)
manifest = []
for uid, text, flac in utterances[::step][:count]:
    wav = out / f"{uid}.wav"
    subprocess.run(["afconvert", "-f", "WAVE", "-d", "LEI16@16000", str(flac), str(wav)], check=True)
    manifest.append({"id": uid, "audio": wav.name, "reference": text.lower()})

(out / "manifest.json").write_text(json.dumps(manifest, indent=2) + "\n")
print(f"wrote {len(manifest)} utterances to {out}")
```

Run: `chmod +x Tools/spike/scripts/fetch-librispeech.sh && Tools/spike/scripts/fetch-librispeech.sh 50`
Expected: `wrote 50 utterances to .../Tests/fixtures/librispeech`. Then `git status --short Tests/fixtures/librispeech` prints nothing (gitignored).

- [ ] **Step 6: Owner records the dictation set**

Ask the owner whether their recordings may be committed to the repo. If **no**, append `Tests/fixtures/dictation/*.wav` to `.gitignore` now.

The owner runs, in their own terminal:
```bash
swift run --package-path Tools/spike zclack-spike record --set dictation
```
Expected: 25 `.wav` files and a 25-item `Tests/fixtures/dictation/manifest.json`. The command is resumable if interrupted.

- [ ] **Step 7: Commit**

```bash
git add Tests/fixtures/dictation/prompts.json Tests/fixtures/dictation/manifest.json Tools/spike .gitignore
git commit -m "feat(spike): add dictation prompts, guided recorder and LibriSpeech fetcher"
```
If the owner consented, also `git add Tests/fixtures/dictation/*.wav` in a separate commit: `git commit -m "test: add owner-recorded dictation fixtures"`.

---

### Task 15: Real-time replay runner with resource sampling

**Files:**
- Create: `Tools/spike/Sources/zclack-spike/ResourceSampler.swift`
- Create: `Tools/spike/Sources/zclack-spike/ProcessWatcher.swift`
- Create: `Tools/spike/Sources/zclack-spike/Results.swift`
- Create: `Tools/spike/Sources/zclack-spike/Replay.swift`
- Modify: `Tools/spike/Sources/zclack-spike/main.swift`

- [ ] **Step 1: In-process resource sampler**

`Tools/spike/Sources/zclack-spike/ResourceSampler.swift`:
```swift
import Darwin
import Foundation

/// Samples this process's physical footprint every 100 ms and CPU time at start/stop.
/// Apple's speech runs partly out of process; see ProcessWatcher for that share.
final class ResourceSampler: @unchecked Sendable {
    private let lock = NSLock()
    private var baseline: UInt64 = 0
    private var peak: UInt64 = 0
    private var startCPU: Double = 0
    private var task: Task<Void, Never>?

    func start() {
        baseline = Self.footprint()
        peak = baseline
        startCPU = Self.cpuSeconds()
        task = Task.detached { [weak self] in
            while !Task.isCancelled {
                self?.sample()
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }

    func stop() -> (peakDeltaMB: Double, cpuSeconds: Double) {
        task?.cancel()
        sample()
        let delta = lock.withLock { peak > baseline ? peak - baseline : 0 }
        return (Double(delta) / 1_048_576, Self.cpuSeconds() - startCPU)
    }

    private func sample() {
        let current = Self.footprint()
        lock.withLock { peak = max(peak, current) }
    }

    static func footprint() -> UInt64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? info.phys_footprint : 0
    }

    static func cpuSeconds() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        let user = Double(usage.ru_utime.tv_sec) + Double(usage.ru_utime.tv_usec) / 1e6
        let system = Double(usage.ru_stime.tv_sec) + Double(usage.ru_stime.tv_usec) / 1e6
        return user + system
    }
}
```

- [ ] **Step 2: External process watcher**

`Tools/spike/Sources/zclack-spike/ProcessWatcher.swift`:
```swift
import Foundation

/// CPU time used by other processes whose name contains any of `names` (e.g. Apple's speech daemon).
struct ProcessWatcher {
    let names: [String]
    private var startTimes: [Int32: Double] = [:]

    init(names: [String]) {
        self.names = names
    }

    mutating func begin() {
        startTimes = Self.snapshot(names)
    }

    func end() -> Double {
        Self.snapshot(names).reduce(0) { total, entry in
            total + max(0, entry.value - (startTimes[entry.key] ?? 0))
        }
    }

    static func snapshot(_ names: [String]) -> [Int32: Double] {
        guard !names.isEmpty else { return [:] }
        let process = Process()
        process.executableURL = URL(filePath: "/bin/ps")
        process.arguments = ["-A", "-o", "pid=,time=,comm="]
        let pipe = Pipe()
        process.standardOutput = pipe
        guard (try? process.run()) != nil else { return [:] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        var result: [Int32: Double] = [:]
        for line in String(decoding: data, as: UTF8.self).split(separator: "\n") {
            let parts = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
            guard parts.count == 3, let pid = Int32(parts[0]) else { continue }
            let command = parts[2].lowercased()
            guard names.contains(where: { command.contains($0.lowercased()) }) else { continue }
            result[pid] = parseCPUTime(String(parts[1]))
        }
        return result
    }

    /// ps TIME format: [[dd-]hh:]mm:ss.ss
    static func parseCPUTime(_ text: String) -> Double {
        var days = 0.0
        var rest = Substring(text)
        if let dash = rest.firstIndex(of: "-") {
            days = Double(rest[..<dash]) ?? 0
            rest = rest[rest.index(after: dash)...]
        }
        let seconds = rest.split(separator: ":").reversed().enumerated().reduce(0.0) { total, part in
            total + (Double(part.element) ?? 0) * pow(60, Double(part.offset))
        }
        return days * 86_400 + seconds
    }
}
```

- [ ] **Step 3: Result types and writers**

`Tools/spike/Sources/zclack-spike/Results.swift`:
```swift
import Foundation
import ZclackCore

struct UtteranceRow: Codable {
    var id: String
    var duration: Double
    var onset: Double
    var firstWord: Double?
    var confirmLatencies: [Double]
    var stopToFinal: Double
    var referenceWords: Int
    var errors: Int
    var reference: String
    var hypothesis: String
}

struct RunResult: Codable {
    var pipeline: String
    var set: String
    var date: Date
    var realtime: Bool
    var coldLoad: Double
    var peakMemDeltaMB: Double
    var cpuSeconds: Double
    var externalCPUSeconds: Double
    var watchedProcesses: [String]
    var audioSeconds: Double
    var modelSizeMB: Double?
    var rows: [UtteranceRow]

    var baseName: String { "\(pipeline)__\(set)" }
}

enum ResultsWriter {
    static func write(_ run: RunResult) throws {
        try FileManager.default.createDirectory(at: Paths.results, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(run).write(to: Paths.results.appending(path: "\(run.baseName).json"))

        var csv = "id,duration_s,onset_s,first_word_s,confirm_p50_s,stop_to_final_s,ref_words,errors,wer,hypothesis\n"
        for row in run.rows {
            let fields: [String] = [
                row.id,
                fmt(row.duration),
                fmt(row.onset),
                fmt(row.firstWord),
                fmt(Stats.median(row.confirmLatencies)),
                fmt(row.stopToFinal),
                String(row.referenceWords),
                String(row.errors),
                fmt(row.referenceWords == 0 ? nil : Double(row.errors) / Double(row.referenceWords)),
                "\"" + row.hypothesis.replacingOccurrences(of: "\"", with: "\"\"") + "\"",
            ]
            csv += fields.joined(separator: ",") + "\n"
        }
        try csv.write(to: Paths.results.appending(path: "\(run.baseName).csv"), atomically: true, encoding: .utf8)
    }
}

func fmt(_ value: Double?) -> String {
    value.map { String(format: "%.3f", $0) } ?? ""
}
```

- [ ] **Step 4: Replay runner**

`Tools/spike/Sources/zclack-spike/Replay.swift`:
```swift
import FluidAudioEngine
import Foundation
import ZclackAudio
import ZclackCore

/// Feeds samples in 100 ms chunks, each released when its audio end time is reached.
func replayStream(_ samples: [Float], start: ContinuousClock.Instant, realtime: Bool) -> AsyncStream<AudioChunk> {
    let chunks = AudioChunk.split(samples)
    return AsyncStream { continuation in
        let feeder = Task {
            for chunk in chunks {
                if realtime {
                    try? await Task.sleep(until: start + .seconds(chunk.endTime), clock: .continuous)
                }
                continuation.yield(chunk)
            }
            continuation.finish()
        }
        continuation.onTermination = { _ in feeder.cancel() }
    }
}

func runSet(_ id: PipelineID, set: FixtureSet, limit: Int?, realtime: Bool, watch: [String]) async throws {
    print("\n=== Pipeline \(id.rawValue) on \(set.name) (\(realtime ? "real-time" : "fast")) ===")

    // Load audio and reference onsets before measuring, so they don't count toward the pipeline.
    let onsetDetector = SpeechOnsetDetector(modelRoot: Paths.modelsRoot)
    var inputs: [(item: FixtureItem, samples: [Float], onset: Double)] = []
    for item in set.items.prefix(limit ?? Int.max) {
        let samples = try AudioFileLoader.loadPipelineSamples(url: set.audioURL(item))
        inputs.append((item, samples, try await onsetDetector.firstOnset(samples)))
    }

    let pipeline = try makePipeline(id)
    let sampler = ResourceSampler()
    var watcher = ProcessWatcher(names: watch)
    sampler.start()
    watcher.begin()

    let loadStart = ContinuousClock.now
    try await pipeline.prepare()
    let coldLoad = seconds(loadStart.duration(to: .now))

    var rows: [UtteranceRow] = []
    var total = WERResult()
    for input in inputs {
        let duration = Double(input.samples.count) / Double(AudioChunk.sampleRate)
        let start = ContinuousClock.now
        let recorder = EventRecorder(start: start)
        try await pipeline.run(audio: replayStream(input.samples, start: start, realtime: realtime)) { recorder.record($0) }
        let finished = recorder.elapsed()

        let latency = LatencyCalculator.compute(
            events: recorder.timedEvents,
            speechOnset: input.onset,
            audioDuration: realtime ? duration : 0,
            finishedAt: finished
        )
        let text = Transcript.final(from: recorder.events)
        let wer = WordErrorRate.compute(reference: input.item.reference, hypothesis: text)
        total = total + wer
        rows.append(UtteranceRow(
            id: input.item.id, duration: duration, onset: input.onset,
            firstWord: latency.firstWord, confirmLatencies: latency.confirmLatencies,
            stopToFinal: latency.stopToFinal, referenceWords: wer.referenceWords, errors: wer.errors,
            reference: input.item.reference, hypothesis: text
        ))
        print(String(format: "%@  WER %5.1f%%  first %@s  stop→final %.2fs  | %@",
                     input.item.id, wer.rate * 100, fmt(latency.firstWord), latency.stopToFinal, text))
    }

    let resources = sampler.stop()
    let run = RunResult(
        pipeline: id.rawValue, set: set.name, date: Date(), realtime: realtime,
        coldLoad: coldLoad, peakMemDeltaMB: resources.peakDeltaMB, cpuSeconds: resources.cpuSeconds,
        externalCPUSeconds: watcher.end(), watchedProcesses: watch,
        audioSeconds: inputs.reduce(0) { $0 + Double($1.samples.count) / Double(AudioChunk.sampleRate) },
        modelSizeMB: modelSizeMB(id), rows: rows
    )
    try ResultsWriter.write(run)
    print(String(format: "Corpus WER %.2f%%, cold load %.2fs, peak mem Δ %.0f MB, CPU %.1fs",
                 total.rate * 100, coldLoad, resources.peakDeltaMB, resources.cpuSeconds))
}

func seconds(_ duration: Duration) -> Double {
    let parts = duration.components
    return Double(parts.seconds) + Double(parts.attoseconds) / 1e18
}
```

- [ ] **Step 5: Wire the command**

In `main.swift`, add inside the `switch` before `default:`:
```swift
    case "run":
        let set = try FixtureSet.load(option("--set") ?? "dictation")
        for id in try PipelineID.parse(option("--pipeline") ?? "all") {
            try await runSet(id, set: set, limit: option("--limit").flatMap(Int.init),
                             realtime: !args.contains("--fast"), watch: options("--watch"))
        }
```

- [ ] **Step 6: Smoke run**

Run: `swift run --package-path Tools/spike zclack-spike run --pipeline all --set dictation --limit 2`
Expected: for each of A, B, C, C-small: two utterance lines and a `Corpus WER` line; `docs/spike/results/` contains `A__dictation.json`/`.csv` and the same for B, C and C-small.

- [ ] **Step 7: Identify Apple's speech process**

While running `swift run --package-path Tools/spike zclack-spike run --pipeline A --set librispeech --limit 5`, in a second terminal run:
`ps -A -o pid,%cpu,comm | sort -k2 -nr | head -8`
Expected: a process other than `zclack-spike` with high CPU whose name relates to speech (for example containing `speech`). Write its exact name in the "Notes" section of `docs/spike/report.md` (Task 16 creates it; keep the name until then). Use it as `--watch <name>` in Task 18.

- [ ] **Step 8: Commit**

```bash
git add Tools/spike docs/spike/results
git commit -m "feat(spike): add real-time replay runner with latency, WER and resource metrics"
```

---

### Task 16: Report generator and template

**Files:**
- Create: `docs/spike/report.md`
- Create: `Tools/spike/Sources/zclack-spike/Report.swift`
- Modify: `Tools/spike/Sources/zclack-spike/main.swift`

- [ ] **Step 1: Report template**

`docs/spike/report.md`:
```markdown
# zclack Spike Report

Date: 2026-11-29 (update when re-run)
Machine: Apple M4 Max, 128 GB, macOS 27.2.1, Xcode 27.2

## Pipelines

| ID | Pass 1 | Pass 2 | Confirmation policy |
|---|---|---|---|
| A | SpeechTranscriber (volatile) | SpeechTranscriber (final) | Apple built-in |
| B | SpeechTranscriber (volatile) | Parakeet TDT 0.6B v3 (FluidAudio) | Silero VAD + re-transcribe |
| C | WhisperKit large-v3-turbo | same | LocalAgreement-2, 1 s step |
| C-small | WhisperKit small.en | same | LocalAgreement-2, 1 s step |

## Method

Fixtures are replayed in 100 ms chunks at 1× real time. Speech onset is the first Silero VAD segment start (same reference for every pipeline). First word = onset to first non-empty text. Confirm = wall time minus end of the confirmed audio span. Stop→final = end of audio feed to pipeline completion. WER uses the shared normalizer (lowercase, no punctuation, numbers spelled out). Memory is peak physical footprint growth of the harness process. Apple speech runs partly in a system process; its CPU is reported separately as "Ext. CPU".

## Results

<!-- results:start -->
(run `zclack-spike report`)
<!-- results:end -->

## License verdicts

| Component | License | Verdict |
|---|---|---|
| Apple Speech (SpeechAnalyzer) | Apple system framework | OK |
| FluidAudio 0.18.5 (traits: []) | Apache-2.0 | OK; networking code present (ADR-007) |
| Parakeet TDT 0.6B v3 weights | CC-BY-4.0 | OK (ADR-005), attribution required |
| Silero VAD weights | see THIRD_PARTY_LICENSES.md | |
| WhisperKit 1.1.1 | MIT | OK |
| Whisper weights | see THIRD_PARTY_LICENSES.md | |

## Accessibility insertion probe

(filled in Task 17)

## Offline verification

(filled in Task 18)

## Notes

## Recommendation

(filled in Task 18)
```

- [ ] **Step 2: Report generator**

`Tools/spike/Sources/zclack-spike/Report.swift`:
```swift
import Foundation
import ZclackCore

func generateReport() throws {
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    let files = try FileManager.default.contentsOfDirectory(at: Paths.results, includingPropertiesForKeys: nil)
        .filter { $0.pathExtension == "json" }
        .sorted { $0.lastPathComponent < $1.lastPathComponent }
    let runs = try files.map { try decoder.decode(RunResult.self, from: Data(contentsOf: $0)) }

    var table = """
    | Pipeline | Set | Items | WER | First word p50 / p90 (s) | Confirm p50 / p90 (s) | Stop→final p50 / p90 (s) | Cold load (s) | Peak mem Δ (MB) | CPU s / audio s | Ext. CPU s | Model size (MB) |
    |---|---|---|---|---|---|---|---|---|---|---|---|

    """
    for run in runs {
        let wer = run.rows.reduce(WERResult()) { $0 + WERResult(substitutions: $1.errors, referenceWords: $1.referenceWords) }
        let first = run.rows.compactMap(\.firstWord)
        let confirms = run.rows.flatMap(\.confirmLatencies)
        let stops = run.rows.map(\.stopToFinal)
        let cells: [String] = [
            run.pipeline,
            run.set,
            String(run.rows.count),
            String(format: "%.2f%%", wer.rate * 100),
            pair(first),
            pair(confirms),
            pair(stops),
            String(format: "%.2f", run.coldLoad),
            String(format: "%.0f", run.peakMemDeltaMB),
            String(format: "%.2f", run.audioSeconds > 0 ? run.cpuSeconds / run.audioSeconds : 0),
            run.watchedProcesses.isEmpty ? "–" : String(format: "%.1f", run.externalCPUSeconds),
            run.modelSizeMB.map { String(format: "%.0f", $0) } ?? "OS-managed",
        ]
        table += "| " + cells.joined(separator: " | ") + " |\n"
    }
    if runs.contains(where: { !$0.realtime }) {
        table += "\nRuns marked fast (not real-time) have meaningless latency columns.\n"
    }

    var report = try String(contentsOf: Paths.report, encoding: .utf8)
    guard let start = report.range(of: "<!-- results:start -->"),
          let end = report.range(of: "<!-- results:end -->") else {
        throw CocoaError(.fileReadCorruptFile)
    }
    report.replaceSubrange(start.upperBound..<end.lowerBound, with: "\n" + table + "\n")
    try report.write(to: Paths.report, atomically: true, encoding: .utf8)
    print("Updated \(Paths.report.path) with \(runs.count) runs")
}

private func pair(_ values: [Double]) -> String {
    guard let p50 = Stats.median(values), let p90 = Stats.percentile(values, 90) else { return "–" }
    return String(format: "%.2f / %.2f", p50, p90)
}
```
`WERResult(substitutions:referenceWords:)` is used only to carry the error total; the breakdown is not reported here.

- [ ] **Step 3: Wire the command**

In `main.swift`, add inside the `switch` before `default:`:
```swift
    case "report": try generateReport()
```

- [ ] **Step 4: Generate**

Run: `swift run --package-path Tools/spike zclack-spike report && sed -n '/results:start/,/results:end/p' docs/spike/report.md`
Expected: a table with one row per smoke run from Task 15.

- [ ] **Step 5: Commit**

```bash
git add Tools/spike docs/spike
git commit -m "feat(spike): add markdown report generator and report template"
```

---

### Task 17: Live mic mode and Accessibility insertion probe

**Files:**
- Create: `Tools/spike/Sources/zclack-spike/Live.swift`
- Modify: `Tools/spike/Sources/zclack-spike/main.swift`
- Create: `Tools/axprobe/Package.swift`
- Create: `Tools/axprobe/Sources/axprobe/main.swift`
- Create: `Tools/axprobe/sandboxed.entitlements`
- Create: `Tools/axprobe/unsandboxed.entitlements`
- Create: `Tools/axprobe/build-app.sh`
- Modify: `.gitignore`
- Modify: `docs/spike/report.md`

- [ ] **Step 1: Live mode**

`Tools/spike/Sources/zclack-spike/Live.swift`:
```swift
import Foundation
import ZclackAudio
import ZclackCore

func live(_ id: PipelineID) async throws {
    guard await MicrophoneSource.requestPermission() else { throw SpikeError.micDenied }
    let pipeline = try makePipeline(id)
    try await pipeline.prepare()
    let mic = MicrophoneSource()
    let stream = try mic.start()
    let recorder = EventRecorder()
    print("Listening with pipeline \(id.rawValue). Press Enter to stop.\n")

    let run = Task.detached {
        try await pipeline.run(audio: stream) { event in
            recorder.record(event)
            render(event, at: recorder.elapsed())
        }
    }
    await Task.detached { _ = readLine() }.value
    mic.stop()
    try await run.value
    print("\nFINAL: \(Transcript.final(from: recorder.events))")
}

private func render(_ event: RecognitionEvent, at time: TimeInterval) {
    switch event {
    case .hypothesis(let text, _):
        print(String(format: "%6.2fs  \u{1B}[90m~ %@\u{1B}[0m", time, text))
    case .confirmed(let text, let span):
        print(String(format: "%6.2fs  \u{1B}[1m✓ %@\u{1B}[0m  [%.2f–%.2f]", time, text, span.start, span.end))
    }
}
```

In `main.swift`, add inside the `switch` before `default:`:
```swift
    case "live": try await live(try PipelineID.parse(option("--pipeline") ?? "B")[0])
```

Run: `swift build --package-path Tools/spike`
Expected: `Build complete!`. The owner tries `swift run --package-path Tools/spike zclack-spike live --pipeline B` and dictates a few sentences: gray `~` lines should appear while speaking, and bold `✓` lines after each pause.

- [ ] **Step 2: AX probe package**

`Tools/axprobe/Package.swift`:
```swift
// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "axprobe",
    platforms: [.macOS(.v26)],
    targets: [.executableTarget(name: "axprobe")],
    swiftLanguageModes: [.v5]
)
```

`Tools/axprobe/Sources/axprobe/main.swift`:
```swift
import AppKit
import ApplicationServices

setvbuf(stdout, nil, _IOLBF, 0)
let sandboxed = ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] != nil
print("AXProbe start. sandboxed=\(sandboxed)")
let promptOptions = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
print("AXIsProcessTrustedWithOptions: \(AXIsProcessTrustedWithOptions(promptOptions))")

for round in 1...5 {
    print("\nRound \(round)/5: focus a text field in the target app. Probing in 6 s…")
    Thread.sleep(forTimeInterval: 6)
    print("Frontmost app: \(NSWorkspace.shared.frontmostApplication?.localizedName ?? "?")")

    let system = AXUIElementCreateSystemWide()
    var focused: CFTypeRef?
    let copyError = AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focused)
    print("  copy focused element: \(describe(copyError))")
    if copyError == .success, let focused {
        let setError = AXUIElementSetAttributeValue(
            focused as! AXUIElement, kAXSelectedTextAttribute as CFString, "[zclack AX \(round)] " as CFString)
        print("  AX set selected text: \(describe(setError))")
    }
    Thread.sleep(forTimeInterval: 0.5)
    pasteProbe("[zclack paste \(round)] ")
    print("  ⌘V posted. Check the target app for '[zclack AX \(round)]' and '[zclack paste \(round)]'.")
}
print("\nAXProbe done.")

func describe(_ error: AXError) -> String {
    error == .success ? "success" : "error \(error.rawValue)"
}

func pasteProbe(_ text: String) {
    let pasteboard = NSPasteboard.general
    let saved = pasteboard.string(forType: .string)
    pasteboard.clearContents()
    pasteboard.setString(text, forType: .string)

    let source = CGEventSource(stateID: .combinedSessionState)
    let vKey: CGKeyCode = 0x09
    let down = CGEvent(keyboardEventSource: source, virtualKey: vKey, keyDown: true)
    down?.flags = .maskCommand
    let up = CGEvent(keyboardEventSource: source, virtualKey: vKey, keyDown: false)
    up?.flags = .maskCommand
    down?.post(tap: .cghidEventTap)
    up?.post(tap: .cghidEventTap)

    Thread.sleep(forTimeInterval: 0.3)
    pasteboard.clearContents()
    if let saved { pasteboard.setString(saved, forType: .string) }
}
```

`Tools/axprobe/sandboxed.entitlements`:
```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>com.apple.security.app-sandbox</key>
    <true/>
</dict>
</plist>
```

`Tools/axprobe/unsandboxed.entitlements`:
```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict/>
</plist>
```

`Tools/axprobe/build-app.sh`:
```bash
#!/usr/bin/env bash
# Builds an ad-hoc signed AXProbe app bundle, sandboxed or not, for local testing only.
set -euo pipefail
MODE="${1:-}"
HERE="$(cd "$(dirname "$0")" && pwd)"
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer

case "$MODE" in
  --sandbox)    NAME=AXProbe-Sandboxed;   BUNDLE_ID=dev.zclack.axprobe.sandboxed;   ENT="$HERE/sandboxed.entitlements" ;;
  --no-sandbox) NAME=AXProbe-Unsandboxed; BUNDLE_ID=dev.zclack.axprobe.unsandboxed; ENT="$HERE/unsandboxed.entitlements" ;;
  *) echo "usage: $0 --sandbox|--no-sandbox" >&2; exit 2 ;;
esac

swift build --package-path "$HERE" -c release
APP="$HERE/build/$NAME.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp "$HERE/.build/release/axprobe" "$APP/Contents/MacOS/$NAME"
cat > "$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
  <key>CFBundleExecutable</key><string>$NAME</string>
  <key>CFBundleName</key><string>$NAME</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>LSMinimumSystemVersion</key><string>26.0</string>
  <key>LSUIElement</key><true/>
</dict>
</plist>
EOF
codesign --force --sign - --options runtime --entitlements "$ENT" "$APP"
codesign -d --entitlements - "$APP"
echo "Built $APP"
```

Append to `.gitignore`:
```
Tools/axprobe/build/
```

- [ ] **Step 3: Build both variants**

Run:
```bash
chmod +x Tools/axprobe/build-app.sh
Tools/axprobe/build-app.sh --sandbox
Tools/axprobe/build-app.sh --no-sandbox
```
Expected: the sandboxed build prints entitlements containing `com.apple.security.app-sandbox`; the unsandboxed build prints none. Both end with `Built …`.

- [ ] **Step 4: Owner runs the probe (sandboxed first)**

Launch it with `open`, so the app (not Terminal) is the process macOS asks about:
```bash
open -W --stdout /tmp/axprobe-sandboxed.log --stderr /tmp/axprobe-sandboxed.log Tools/axprobe/build/AXProbe-Sandboxed.app
```
On first launch macOS shows an Accessibility prompt. The owner grants it in System Settings › Privacy & Security › Accessibility, then runs the command again. During the 5 rounds the owner focuses a text field in, in order: TextEdit, Safari (any page's text area), Notes, Slack, VS Code. Then: `cat /tmp/axprobe-sandboxed.log`.

Repeat with `AXProbe-Unsandboxed.app` and `/tmp/axprobe-unsandboxed.log`.

- [ ] **Step 5: Record results**

Replace "(filled in Task 17)" in `docs/spike/report.md` with a table built from the two logs and what the owner saw in each app:
```markdown
| App | Sandboxed: AX set | Sandboxed: ⌘V paste | Unsandboxed: AX set | Unsandboxed: ⌘V paste |
|---|---|---|---|---|
| TextEdit | | | | |
| Safari | | | | |
| Notes | | | | |
| Slack | | | | |
| VS Code | | | | |
```
Fill each cell with `works`, `API success, no text`, or `error <code>`. Add one line: was `AXIsProcessTrustedWithOptions` `true` for the sandboxed build after granting?

- [ ] **Step 6: Commit**

```bash
git add Tools/spike Tools/axprobe .gitignore docs/spike/report.md
git commit -m "feat(spike): add live mic mode and sandbox AX insertion probe"
```

---

### Task 18: Run the evaluation, verify offline, recommend

**Files:**
- Modify: `docs/spike/report.md`
- Modify: `DECISIONS.md`
- Modify: `THIRD_PARTY_LICENSES.md` (only if versions changed)
- Results: `docs/spike/results/*`

- [ ] **Step 1: Full real-time runs**

Run (replace `<speechd>` with the process name found in Task 15 Step 7):
```bash
swift run -c release --package-path Tools/spike zclack-spike run --pipeline all --set dictation --watch <speechd>
swift run -c release --package-path Tools/spike zclack-spike run --pipeline all --set librispeech --watch <speechd>
```
Expected: every pipeline completes both sets; 8 JSON + 8 CSV files in `docs/spike/results/`. Real-time runs take roughly the total audio length × 4 pipelines.

- [ ] **Step 2: Generate the table**

Run: `swift run --package-path Tools/spike zclack-spike report`
Expected: `Updated …/docs/spike/report.md with 8 runs`.

- [ ] **Step 3: Offline verification (owner)**

The owner turns Wi-Fi off and unplugs Ethernet, then runs:
```bash
swift run -c release --package-path Tools/spike zclack-spike run --pipeline all --set dictation --limit 3
```
Expected: all four pipelines complete with WER similar to Step 1. Replace "(filled in Task 18)" under "Offline verification" with the outcome. If any pipeline fails offline, record the error verbatim; it is a blocker for that pipeline.

The owner turns networking back on, then re-runs Step 1 for the dictation set only, so the results files reflect the full set again, and re-runs Step 2.

- [ ] **Step 4: ANE/GPU power (optional, owner)**

If the owner wants accelerator numbers: in one terminal run `sudo powermetrics --samplers cpu_power,gpu_power,ane_power -i 1000 -n 30 > /tmp/pm-<id>.txt`. In another, run `zclack-spike run --pipeline <id> --set librispeech --limit 5` at the same time. Then summarize mean ANE/GPU/CPU mW per pipeline under "Notes". Skip and say so if not done.

- [ ] **Step 5: Write the recommendation**

Replace "(filled in Task 18)" under "Recommendation" in `docs/spike/report.md` with:
1. The recommended stack (pass 1 engine, pass 2 engine and policy), and why, citing table numbers (WER on both sets, first-word p50, confirm p50, stop→final p90, memory, model size).
2. The sandbox decision from the AX probe: keep App Sandbox, or drop it and enforce no-network via CI.
3. The ADR-007 option this implies, if FluidAudio is in the stack.
4. Risks and what to measure next.

Selection rule (apply in order, state which rule decided):
- Prefer the pipeline with the lowest dictation-set WER, unless its stop→final p90 exceeds 1.5 s (the spec's insertion wait cap).
- Among pipelines within 1 percentage point of WER, prefer lower first-word p50, then smaller shipped model size.
- Prefer fewer third-party dependencies when everything else ties (A beats B beats C).

- [ ] **Step 6: Log the decision**

Append to `DECISIONS.md`:
```markdown

## ADR-008: Speech stack chosen from spike
- **Date:** <date of Step 5>
- **Status:** Proposed (owner to accept)
- **Context:** Spike results in `docs/spike/report.md` (A: Apple-only, B: Apple + Parakeet, C: WhisperKit + LocalAgreement).
- **Decision:** <recommended stack from Step 5>
- **Sandbox:** <keep / drop, with AX probe evidence>
- **Consequences:** <dependencies to ship, model to bundle (ADR-004), ADR-007 resolution>
```
Fill each `<…>` with the Step 5 content. Do not leave angle-bracket text in the committed file.

- [ ] **Step 7: Commit**

```bash
git add docs/spike DECISIONS.md THIRD_PARTY_LICENSES.md
git commit -m "docs(spike): add evaluation results and stack recommendation"
```

- [ ] **Step 8: Hand off**

Tell the owner the recommendation, the AX probe outcome, and that ADR-008 needs their acceptance before the scaffolding plan (Xcode app target, PRIVACY.md, entitlements, CI checks) is written.
