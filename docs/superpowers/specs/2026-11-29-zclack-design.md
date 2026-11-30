# zclack (zero clack) — Design Spec

Date: 2026-11-29
Status: Approved design; spike pending

## 1. Product summary

zclack is a native macOS menu bar app for live, fully on-device dictation. Text appears
instantly as gray "hypothesis" text in a floating panel, is revised in place as a stronger
model confirms each utterance, gets punctuation/casing cleanup, and is inserted into the
focused app when the user stops dictating. No audio or text ever leaves the device.

### Owner decisions (2026-11-29)

| Question | Decision |
|---|---|
| Primary use case | Dictation into other apps (short-to-medium bursts) |
| Insertion timing | Final text inserted once, on stop. Hypothesis/revision lives only in zclack's panel |
| Distribution channel | Direct download, Developer ID + notarization. Mac App Store not targeted |
| Third-party model acquisition | Bundle one default model in the app; allow user-imported model files. No network entitlement |
| Parakeet weights (CC-BY-4.0) | Approved for spike and potential shipping, attribution via Acknowledgements |

### Non-goals (MVP)

Speaker diarization, meeting capture from other apps, translation, iOS, live in-place editing
inside the target app, Mac App Store build.

## 2. Hard constraints

- **Licensing:** only MIT, Apache-2.0, BSD-2/3, ISC, zlib, Apple system frameworks, plus
  owner-approved exceptions recorded in `DECISIONS.md` (currently: CC-BY-4.0 for Parakeet
  weights). No GPL/LGPL/AGPL/SSPL/source-available code; no copying from GPL projects. Every
  dependency and model is recorded in `THIRD_PARTY_LICENSES.md` with version, source URL,
  license, and verification date.
- **Privacy:** no network entitlement, no networking code paths, no telemetry, no crash SDKs,
  no update checks. History is off by default, local only, deletable, excluded from backup and
  sync. Guarantees are documented in `PRIVACY.md` and enforced by CI checks.
- **Platform:** Swift 6 / SwiftUI, Apple Silicon, macOS 26+. Build with Xcode 27.2
  (`DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`).

## 3. Architecture

### 3.1 Repository layout

```
zeroclack/
  App/                 SwiftUI menu bar app (Xcode project)
  Packages/
    ZclackCore/        UI-independent pipeline logic; zero third-party dependencies
    ZclackEngines/     engine adapters, one SwiftPM target per engine:
                         AppleSpeechEngine, FluidAudioEngine, WhisperKitEngine
  Tools/spike/         evaluation CLI (SwiftPM executable)
  Tools/ci/            privacy and license verification scripts
  Tests/fixtures/      audio + reference transcripts
  docs/                specs, spike report
  DECISIONS.md  PRIVACY.md  THIRD_PARTY_LICENSES.md  README.md
```

`ZclackCore` holds all logic (segment state, merging, cleanup rules, WER). Each engine is its
own target so that dropping an engine removes its dependency from the package graph and from
the shipped binary.

### 3.2 Core protocols (ZclackCore)

| Protocol | Responsibility |
|---|---|
| `AudioSource` | Emits 16 kHz mono PCM buffers (mic via AVAudioEngine, or file) |
| `StreamingRecognizer` | Pass 1. Audio in, `Hypothesis(text, isVolatile, timeRange)` out |
| `SegmentRecognizer` | Pass 2. Closed audio segment in, `ConfirmedSegment` out |
| `UtteranceDetector` | Audio in, segment open/close events out (Silero VAD or engine endpointing) |
| `TextCleaner` | Pass 3. `async (String, CleanupContext) -> String`; rules chained with optional LLM |
| `TranscriptStore` | Session model; publishes immutable snapshots to UI |
| `Inserter` | Inserts final text into the focused app |

### 3.3 Concurrency

One actor per pass, connected by `AsyncStream`. Pass 2 and pass 3 run on their own tasks and
can never stall pass 1. On stop, the session waits at most 1.5 s for outstanding pass-2 work,
then falls back to pass-1 finalized text for any unconfirmed segment. Pass 3 has an 800 ms
budget per segment; on timeout the uncleaned text is used.

### 3.4 Insertion

Once, on stop. Primary path: `AXUIElement` set selected text on the focused element. Fallback:
save clipboard, write text, synthesize ⌘V, restore clipboard. If secure event input is active
(`IsSecureEventInputEnabled`), never insert; keep text in the panel with a Copy button.

### 3.5 Entitlements and sandbox

Target: App Sandbox enabled, `com.apple.security.device.audio-input`, no
`com.apple.security.network.client`. Open risk: AX insertion into other apps may not work from
a sandboxed app. The spike tests this. If sandboxing blocks insertion, the fallback (recorded
in `DECISIONS.md`) is to ship non-sandboxed with Hardened Runtime and enforce "no networking"
through the CI binary checks in §6.3.

### 3.6 Model management

- One default model bundled in `Resources/Models` (Parakeet TDT v3 if pipeline B wins).
- User-imported models copied into `~/Library/Application Support/zclack/Models` and verified
  against a SHA-256 manifest shipped with the app. Unknown or mismatched files are refused.
- Apple speech assets are managed by the OS via `AssetInventory`. zclack asks the user before
  requesting installation, because the OS downloads them; this is disclosed in `PRIVACY.md`.

## 4. Data flow

```
Hotkey down → Session.start
  Mic ─┬─> Pass1 StreamingRecognizer ──> volatile / finalized hypotheses ─┐
       ├─> UtteranceDetector ──> segment close @ t                         │
       └─> RingBuffer (session audio, RAM only)                            │
  segment close ─> Pass2 SegmentRecognizer(audio[t0-200ms … t1+200ms])     │
              ─> ConfirmedSegment ─> Pass3 TextCleaner ─> CleanedSegment   │
  TranscriptStore <────────────────────────────────────────────────────────┘
       └─> snapshots ─> floating panel
Hotkey up / toggle → flush last segment → wait ≤ 1.5 s → join cleaned text → Inserter
```

### 4.1 Segment states

`volatile → finalized (pass 1) → confirmed (pass 2) → cleaned (pass 3)`. Any stage that fails
or times out leaves the segment at its best available text.

### 4.2 Merge rules (pure functions, heavily tested)

- On segment close at `[t0, t1]`, pass-1 words whose time range falls inside are replaced by
  pass-2 text. Words straddling a boundary are assigned by time midpoint.
- Pass-2 input is padded by 200 ms on each side; duplicate tokens at segment seams are removed
  by edit-distance alignment of boundary tokens.
- Segments are force-cut at 20 s at the lowest-energy frame.
- Pass-2 results may arrive out of order; the store orders by segment index.

### 4.3 Cleanup contract (pass 3)

1. Deterministic rules first: capitalization, spacing, filler removal ("um", "uh",
   "you know" as a standalone filler), spoken punctuation ("comma", "period", "new line").
2. Optional LLM (Apple Foundation Models first; MLX model only if needed and license-cleared)
   with a strict "minimal edits, never change meaning" prompt.
3. LLM output is rejected, falling back to rules output, if it changes more than ~15% of
   tokens, or adds/drops any number, proper noun, or negation.
4. Cleanup is toggleable (rules and LLM separately) and never blocks passes 1–2.

## 5. UI

- `MenuBarExtra` with start/stop, settings, acknowledgements, quit.
- Floating non-activating `NSPanel` (never steals focus): confirmed text in primary color,
  volatile text in gray, cleaned text with a subtle fade-in.
- Global hotkey via Carbon `RegisterEventHotKey` (press and release events; push-to-talk works
  without Input Monitoring permission). Modes: push-to-talk or toggle.
- Settings: model choice, cleanup rules on/off, cleanup LLM on/off, history on/off, audio
  retention on/off, hotkey, hotkey mode.
- Acknowledgements view renders `THIRD_PARTY_LICENSES.md`.

### 5.1 History

Off by default. SwiftData store in Application Support, CloudKit disabled,
`isExcludedFromBackup = true`. Audio stored only if a separate toggle is on. Per-entry and
delete-all actions.

### 5.2 Error handling

| Condition | Behavior |
|---|---|
| Microphone permission denied | Guided prompt to System Settings |
| Apple speech assets missing | Ask user, then request install via `AssetInventory` |
| Model hash mismatch / missing | Refuse to load, show reason, fall back to Apple engine |
| Accessibility permission denied | Clipboard-paste fallback |
| Secure input active | Never insert; text stays in panel with Copy button |
| Pass 2 / pass 3 timeout | Use best available text (see §3.3) |

## 6. Testing

### 6.1 Spike harness (`Tools/spike`, first deliverable)

- `zclack-spike run --pipeline A|B|C --input Tests/fixtures/ --realtime` feeds files in chunks
  at 1× wall-clock rate so latencies match live use.
- `zclack-spike live --pipeline A|B|C` uses the microphone and prints hypothesis vs confirmed
  text.
- Output: `docs/spike/report.md` and raw CSV.

| Pipeline | Pass 1 | Pass 2 | Confirmation policy |
|---|---|---|---|
| A | SpeechTranscriber (volatile) | SpeechTranscriber (finalized) | Apple built-in |
| B | SpeechTranscriber (volatile) | Parakeet TDT 0.6B v3 via FluidAudio | VAD re-transcribe |
| C | WhisperKit (small / large-v3-turbo) | same model | LocalAgreement-2 |

Metrics per pipeline: latency to first word (VAD speech onset → first token), latency to
confirmed text (segment end → confirmed), stop-to-insert latency, WER (own normalizer:
lowercase, strip punctuation, normalize number forms), CPU and memory (peak/mean via
`task_info`), model size on disk, cold load time, ANE/GPU power (optional, via owner-run
`sudo powermetrics`), and a license verdict per component. The spike also builds a sandboxed
test app to verify AX insertion into TextEdit, Safari, Notes, Slack, and VS Code.

Test set:
- ~25 owner-recorded dictation clips (emails, numbers, names, technical terms, some background
  noise) from a prompt sheet; committed to the repo with owner consent.
- 50 LibriSpeech test-clean utterances (CC-BY-4.0), fetched by a dev-only script, never
  committed, never shipped.

Spike is done when the report is written, a stack is recommended, and the decision is logged
in `DECISIONS.md`.

### 6.2 Unit tests (Swift Testing, test-first, in ZclackCore)

- Merge: boundary-word assignment, seam dedup, force-cut, out-of-order pass-2 results.
- Segment state machine: timeouts and fallbacks.
- Cleanup contract: fixed set of ~100 input/expected pairs; invariants (numbers, negations,
  proper nouns preserved; idempotent; edit-ratio cap) run against both the rules cleaner and an
  injected LLM cleaner.
- WER calculator; model manifest hash verification.

### 6.3 Privacy and license CI checks (`Tools/ci`)

- `codesign -d --entitlements` on the built app shows App Sandbox on, audio input on, and no `network.client`/`network.server` or temporary-exception entitlements (ADR-008).
- Every library the app binary links (`otool -L`) is under `/System/Library/` or `/usr/lib/`.
- The app calls `FluidOffline.enforce()` at launch (ADR-007, option a), and no WhisperKit code is linked into the app.
- Every package in each `Package.resolved` appears in `THIRD_PARTY_LICENSES.md`.

## 7. Candidate license status (preliminary, 2026-11-29)

To be formally re-verified and recorded at adoption.

| Component | License observed | Status |
|---|---|---|
| Apple Speech / SpeechAnalyzer | Apple system framework | OK |
| Apple Foundation Models | Apple system framework + Apple acceptable-use requirements | OK; review terms before shipping |
| FluidAudio (code) | Apache-2.0 | OK |
| Parakeet TDT 0.6B v3 (weights) | CC-BY-4.0 (NVIDIA card); FluidAudio CoreML card shows conflicting tags | Owner-approved exception |
| Silero VAD (CoreML via FluidAudio) | to verify (upstream believed MIT) | Verify in spike |
| WhisperKit (code) | MIT | OK |
| Whisper weights | to verify (upstream believed MIT) | Verify in spike |
| Nemotron streaming (FluidAudio) | `nvidia-open-model-license` tag, conflicting text | Excluded unless owner approves after review |
| LibriSpeech (test data only) | CC-BY-4.0 | Dev-only; not shipped |
