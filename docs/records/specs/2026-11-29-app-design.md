# zclack (zero clack) — Design Spec

> **Record.** The first design, written 2026-11-29 and updated until 2026-12-22. It does not include [ADR-020](../../../DECISIONS.md#adr-020-pass-2-hears-the-speech-around-a-pause-together) and [ADR-021](../../../DECISIONS.md#adr-021-a-word-said-again-after-a-pause-is-written-once). Code comments that say "spec §" mean the sections below. For zclack as it is now, read [the architecture](../../architecture.md).

Date: 2026-11-29
Status: Approved design; spike complete (ADR-008); dictation core slice built (ADR-009)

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
- **Privacy:** App Sandbox on with no network entitlement, so macOS blocks every network
  connection the app makes. zclack's own shipped code has no networking or download code
  paths (the dev-only model downloader lives in `FluidModelDownload`, which the app does not
  link). FluidAudio's library downloader is linked but unreachable: `ModelHub.offlineMode =
  true` is set at launch and the sandbox blocks it anyway (ADR-007, ADR-008). No telemetry,
  no crash SDKs, no update checks. History is off by default, local only, deletable, excluded from backup and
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
                         AppleSpeechEngine, FluidAudioEngine, FluidModelDownload (dev only), WhisperKitEngine (spike only)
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
then falls back to pass-1 finalized text for any unconfirmed segment. Pass 3's model has a
budget per segment of 800 ms plus 10 ms per word beyond 40, at most 2 s; on timeout the
rules-cleaned text is used. On stop, the session waits at most 0.8 s more for pass-3 model work
(ADR-010).

### 3.4 Insertion

Once, on stop, by paste only (ADR-008): save the clipboard, write the text, synthesize ⌘V with
`CGEvent` (requires the Accessibility permission), then restore the clipboard about 1 s later (unless something else changed it; clipboard items marked concealed or transient, such as a copied password, are not restored). The spike's AX
probe showed App Sandbox blocks reading other apps' focused elements (`-25204`), so the
`AXUIElement` path is unavailable while the app stays sandboxed. If secure event input is active
(`IsSecureEventInputEnabled`), never insert; keep text in the panel with a Copy button.

### 3.5 Entitlements and sandbox

Decided in ADR-008: App Sandbox enabled with Hardened Runtime. The entitlements are exactly
`com.apple.security.app-sandbox`, `com.apple.security.device.audio-input` and (ADR-016, pending
owner sign-off) `com.apple.security.files.user-selected.read-only`, which lets zclack read only the
folder the user picks for model import; there is no `network.client` or `network.server`
entitlement, so the sandbox blocks all network access.
FluidAudio's library downloader is linked but unreachable: `FluidOffline.enforce()` sets
`ModelHub.offlineMode = true` at launch, before any engine is created (ADR-007 option a).
The AX probe showed the sandbox blocks AX element access (-25204), so insertion is paste-only:
pasteboard + synthesized ⌘V, which worked in TextEdit, Safari, Notes, Slack and VS Code. The
CI checks in §6.3 enforce this configuration on every build.

### 3.6 Model management

- One default model bundled in `Resources/Models` (Parakeet TDT v3 + Silero VAD), staged at build time from a local folder and verified against `Tools/models/models.sha256` (ADR-009).
- User-imported models (ADR-016, built 2026-12-02): Settings › Dictation › Advanced › **Import Model…** (ADR-018) opens a
  folder picker (read-only access to that folder only). The chosen model folder is copied into the
  container's Application Support (`Models/<id>/`, the bundle's layout) and verified against the
  import manifest shipped in the app: `Contents/Resources/models.sha256` (byte for byte
  `Tools/models/models.sha256`) plus `models.json` (id, display name, role, license per model).
  The model is identified from the folder's name or top-level items before anything is walked,
  and the walk is bounded by the manifest (the deepest model path plus one level, twice the
  largest model's files and folders), so a wrong folder is
  never crawled. The copy goes to a work folder first, is checked file by file (exact file set,
  every SHA-256), then swapped into place atomically; unknown, missing or mismatched files are
  refused with the reason and nothing is left behind. Finder's `.DS_Store` and AppleDouble `._*`
  files are ignored; symbolic links are refused. The folder's read access is given back when the
  import ends.
- The manifest lists only approved, registered models: Parakeet TDT 0.6B v3 (CC-BY-4.0, ADR-005)
  and Silero VAD (MIT). Adding one is a manifest change plus a `THIRD_PARTY_LICENSES.md` row
  (enforced by `check-licenses.sh`) and owner approval.
- Each role (speech, voice activity) loads the copy chosen in Settings if it is usable, else the
  bundled copy, else a verified imported one. Imported copies are hashed at import only; at launch
  each file's size, modification and status-change times and inode are compared with the import
  record (and the manifest version), and only a copy that differs is fully re-hashed before use.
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
Hotkey up / toggle → flush last segment → wait ≤ 1.5 s (+ ≤ 0.8 s for cleanup) → join cleaned
text → final rules pass → Inserter
```

### 4.1 Segment states

`volatile → finalized (pass 1) → confirmed (pass 2) → cleaned (pass 3)`. Any stage that fails
or times out leaves the segment at its best available text.

### 4.2 Merge rules (pure functions, heavily tested)

- On segment close at `[t0, t1]`, pass-1 words whose time range falls inside are replaced by
  pass-2 text. Words straddling a boundary are assigned by time midpoint.
- Pass-2 input is padded by 200 ms on each side; duplicate tokens at segment seams are removed
  by edit-distance alignment of boundary tokens.
- Silero closes a segment after a pause of about 0.77 s (minimum silence 0.5 s, in 256 ms
  windows; ADR-013).
- With the cleanup rules on, two seam rules run between adjacent segments: a sentence split at a
  pause before "and", "but", "or", "so" or "because" is joined (ADR-010), and a restart that the
  pause split (the earlier segment's last sentence, 1–4 words, repeated at the start of the next
  one) is dropped (ADR-013).
- Segments are force-cut at 20 s at the lowest-energy frame.
- Pass-2 results may arrive out of order; the store orders by segment index.

### 4.3 Cleanup contract (pass 3)

1. Deterministic rules first: capitalization, spacing, filler removal ("um", "uh", "erm",
   "hmm", "you know" as a standalone filler, and filler openers such as "so yeah" or "okay so"
   at the start of a sentence). Spoken punctuation is limited to "new line" / "new paragraph",
   and only when said as their own phrase (standalone, at a pause or after punctuation); other
   punctuation comes from the recognizers.
   Spoken numbers become digits where a writer would use them (counts from 10, times, dates,
   years, money, percent, decimals, digit runs; ADR-011).
2. Optional LLM: Apple Foundation Models' on-device `SystemLanguageModel` only, never Private
   Cloud Compute, with a strict "minimal edits, never change meaning" prompt (ADR-010).
3. LLM output is rejected, falling back to rules output, if it changes more than 35% of words
   ("Tidy", ADR-010), adds, drops or changes the value of any number ("five" and "5" are
   equal), name or negation, changes the line breaks, or is empty or much longer.
4. Two-phase, per segment: the rules apply to each pass-2 segment as it arrives, and the model
   refines it afterwards in the background. On stop, a final rules pass runs over the whole text.
5. Cleanup is toggleable (rules and LLM separately) and never blocks passes 1–2.

## 5. UI

- `MenuBarExtra` with a status line, one item that fixes a problem, start/stop, Copy Last Dictation,
  history, settings, quit (ADR-018).
- Floating non-activating `NSPanel` (never steals focus): confirmed text in primary color,
  volatile text in gray, cleaned text with a subtle fade-in.
- Global hotkey via Carbon `RegisterEventHotKey` (press and release events; push-to-talk works
  without Input Monitoring permission). Modes: push-to-talk or toggle.
  Default ⌃⌥Space, hold to talk (ADR-009); configurable in Settings (ADR-014).
- Settings window (ADR-014, built 2026-12-02; tabs reorganized by ADR-018), opened from the menu
  (⌘,):
  - General: hotkey (recorder: next key-down in zclack's own window, needs ⌃/⌥/⌘ or a
    function key, Esc cancels, reset to ⌃⌥Space, warns on a macOS shortcut clash), hotkey mode,
    Open at Login, permission status, Run Setup Again….
  - Dictation: cleanup rules on/off, cleanup LLM on/off, Parakeet refinement or Apple only (no
    pass 2), and under Advanced the models list (§3.6): bundled and imported copies with the one
    in use, Import Model… and Remove.
  - Privacy: history on/off, audio on/off, show history, delete all history (§5.1).
  - About: version and build, privacy notice, acknowledgements.
- Acknowledgements view renders `THIRD_PARTY_LICENSES.md`.

### 5.1 History

Off by default. SwiftData store in Application Support, CloudKit disabled,
`isExcludedFromBackup = true`. Audio stored only if a separate toggle is on. Per-entry and
delete-all actions.

Built 2026-12-02 (ADR-015):

- **Switches** (Settings → Privacy): **Save history** (off) and **Also save audio** (off, only
  available while history is on; turning history off turns it off too). Turning history off with
  entries saved asks **Keep History** or **Delete History**. **Delete All History…** asks first.
- **Storage:** one folder, `Application Support/History.noindex` in the sandbox container:
  `History.store` (SwiftData, `ModelConfiguration(cloudKitDatabase: .none)`, no app group) plus
  `Audio/<id>.wav`. The folder is `isExcludedFromBackup = true` and kept out of Spotlight (the
  `.noindex` name and a `.metadata_never_index` file). The store is opened only when history is on
  or a folder exists. Versioned schema (`HistorySchemaV1`) with a migration plan.
  `check-privacy.sh` (comments and strings ignored) fails on a `ModelConfiguration` without
  CloudKit off, a `ModelContainer` without `configurations:`, `.modelContainer(`, a CloudKit
  import or CloudKit sync classes.
- **Per dictation that produced text:** date, final text, outcome (pasted, copied, or kept after
  an engine failure), duration (microphone on), whether Parakeet refined it and whether AI cleanup
  was on. Not the target app or window. Text blocked by secure input is never saved.
- **Audio** (both switches on): `DictationSession.start(keepingAudio:)` copies the chunks the
  recognizer already receives (no extra capture); written as 16-bit 16 kHz mono WAV.
- **History window** (menu **History…**, shown while history is on or entries exist): newest
  first, search, Copy (`writeLocal`), Play/Stop (`AVAudioPlayer`), Delete Audio, Delete, Delete
  All…. Deletes are immediate (no trash); Delete All, "turn off + Delete", the last delete and
  turning off with nothing saved remove the folder. Delete All is available whenever the folder
  exists, even if the store can't be opened.

### 5.2 Error handling

| Condition | Behavior |
|---|---|
| Microphone permission denied | Guided prompt to System Settings |
| Apple speech assets missing | Ask user, then request install via `AssetInventory` |
| Model hash mismatch / missing | Refuse to load, show reason, fall back to Apple engine |
| Accessibility permission denied | Clipboard-paste fallback |
| Secure input active | Never insert; text stays in panel with Copy button |
| Pass 2 / pass 3 timeout | Use best available text (see §3.3) |
| Input device changes mid-dictation | Restart capture on the new input, same audio stream; if impossible or no input left, end as a stop (insert text so far) and say why (ADR-012) |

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

- The built app's signature is valid, its entitlements are exactly App Sandbox, audio input and user-selected read-only file access (an allowlist; any other key fails, including read-write file access and bookmarks), hardened runtime is on, and the bundle holds no code besides the main executable (ADR-008).
- Every library the app executable links (`otool -L`, every architecture) is under `/System/Library/` or `/usr/lib/`.
- The app links exactly five package products, `ZclackCore`, `ZclackAudio`, `AppleSpeechEngine`, `FluidAudioEngine` and `AppleIntelligenceEngine`, and no WhisperKit or `FluidModelDownload` object is in its Release link inputs.
- No source (app, packages, spike) names Private Cloud Compute, and the executable references it neither as a symbol (`nm -u`) nor as a string; the check fails closed on tool errors (ADR-010).
- The app calls `FluidOffline.enforce()` at launch (ADR-007, option a); an app-hosted test confirms offline mode is on after launch.
- Every remote package in each committed `Package.resolved` and in the app's own package resolution has a `THIRD_PARTY_LICENSES.md` row with the same source URL.
- The app's bundled model files are exactly those in `Tools/models/models.sha256`, each with its recorded SHA-256.
- The app's import manifest (`Contents/Resources/models.sha256`, `models.json`) is byte for byte `Tools/models`, and every model in `models.json` has a `THIRD_PARTY_LICENSES.md` row naming its license (ADR-016).
- A self-test plants a violation for each check and confirms it fails.

## 7. Candidate license status (preliminary, 2026-11-29)

To be formally re-verified and recorded at adoption.

| Component | License observed | Status |
|---|---|---|
| Apple Speech / SpeechAnalyzer | Apple system framework | OK |
| Apple Foundation Models | Apple system framework + Apple acceptable-use requirements | Adopted, on-device `SystemLanguageModel` only (ADR-010); review terms before shipping |
| FluidAudio (code) | Apache-2.0 | OK |
| Parakeet TDT 0.6B v3 (weights) | CC-BY-4.0 (NVIDIA card); FluidAudio CoreML card shows conflicting tags | Owner-approved exception |
| Silero VAD (CoreML via FluidAudio) | to verify (upstream believed MIT) | Verify in spike |
| WhisperKit (code) | MIT | OK |
| Whisper weights | to verify (upstream believed MIT) | Verify in spike |
| Nemotron streaming (FluidAudio) | `nvidia-open-model-license` tag, conflicting text | Excluded unless owner approves after review |
| LibriSpeech (test data only) | CC-BY-4.0 | Dev-only; not shipped |
