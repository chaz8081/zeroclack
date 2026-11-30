# Decisions

Short ADR-style log. Newest last. Every license or privacy trade-off gets an entry.

---

## ADR-001: Primary use case is dictation into other apps
- **Date:** 2026-11-29
- **Status:** Accepted
- **Context:** Pass design, segment lengths, and UI depend on whether zclack targets short dictation bursts or long-form transcripts.
- **Decision:** Optimize for short-to-medium dictation into the focused app. Long-form transcription is not an MVP goal.
- **Consequences:** Per-utterance latency and accuracy matter most. Segments are capped at 20 s.

## ADR-002: Insert final text once, on stop
- **Date:** 2026-11-29
- **Status:** Accepted
- **Context:** Revising text in place inside another app is fragile (undo stacks, cursor moves, apps that ignore AX writes).
- **Decision:** Hypothesis and revision text live only in zclack's floating panel. Cleaned text is inserted once when the user stops.
- **Consequences:** Robust across apps. Pass 3 can revise everything before insertion. Live in-place editing is out of scope.

## ADR-003: Distribute directly (Developer ID + notarization)
- **Date:** 2026-11-29
- **Status:** Accepted; sandbox question resolved by ADR-008 (keep sandbox, paste-only insertion)
- **Context:** The Mac App Store requires App Sandbox, which may block Accessibility-based text insertion into other apps.
- **Decision:** Target direct distribution. Keep App Sandbox on with no network entitlement if AX insertion works under it; otherwise ship non-sandboxed with Hardened Runtime and enforce "no networking" via CI binary checks. The spike decides which (follow-up ADR).
- **Consequences:** No Mac App Store build for now.

## ADR-004: Bundle one model, allow user import; no network entitlement
- **Date:** 2026-11-29
- **Status:** Accepted
- **Context:** The shipping app must not have `com.apple.security.network.client`, so third-party models need an offline acquisition path.
- **Decision:** Bundle one default model in the app. Allow importing additional model files, verified against a SHA-256 manifest. Apple speech assets are installed by the OS via `AssetInventory`, only after the user agrees.
- **Consequences:** Larger app download. The OS-managed Apple asset download is disclosed in `PRIVACY.md`.
- **Privacy note:** The OS, not zclack, contacts Apple to fetch speech assets. zclack itself has no network access.

## ADR-005: Approve CC-BY-4.0 for NVIDIA Parakeet TDT 0.6B v3 weights
- **Date:** 2026-11-29
- **Status:** Accepted (license exception approved by owner)
- **Context:** Parakeet TDT 0.6B v3 is the strongest candidate for pass 2. NVIDIA's model card lists CC-BY-4.0, which is not on the default permissive list. FluidAudio's CoreML conversion card shows conflicting tags (`cc-by-4.0` tag vs "Apache 2.0" text).
- **Terms summary:** Commercial use allowed. Requires attribution, a link to the license, and an indication of changes (e.g., CoreML conversion). No non-commercial or usage-based restrictions. Attribution is satisfied by the Acknowledgements view.
- **Decision:** Allowed for the spike and for shipping, treating CC-BY-4.0 as the governing license.
- **Consequences:** `THIRD_PARTY_LICENSES.md` and the Acknowledgements view must credit NVIDIA, link CC-BY-4.0, and note the CoreML conversion by FluidInference.

## ADR-006: Exclude NVIDIA Nemotron streaming weights pending review
- **Date:** 2026-11-29
- **Status:** Accepted
- **Context:** FluidAudio's Nemotron streaming CoreML model is tagged `nvidia-open-model-license`, a bespoke license.
- **Decision:** Not evaluated or adopted unless the owner approves after a terms summary.

## ADR-007: FluidAudio contains model-download networking code
- **Date:** 2026-11-29
- **Status:** Resolved by ADR-008: option (a)
- **Context:** FluidAudio includes a Hugging Face downloader built on `URLSession`. The spec's CI check requires the shipped binary to reference no `URLSession` symbols. FluidAudio offers `ModelHub.offlineMode = true`, which makes every download path throw.
- **Context:** FluidAudio's `NemoTextProcessing` binary target is downloaded at package resolve time even with `traits: []`; verified not compiled or linked (verbose build log has zero references, test binary has no NemoTextProcessing symbols).
- **Decision (spike):** Use FluidAudio 0.18.5 with `traits: []` (drops the prebuilt NemoTextProcessing binary, TTS and diarization) and `offlineMode = true` at load time. Downloads happen only in the dev-only `fetch-models` command.
- **Options before shipping:** (a) keep FluidAudio and change the CI check to "no network entitlement + App Sandbox + offlineMode set at startup"; (b) vendor only the Apache-2.0 ASR/VAD sources we use, without the downloader, keeping FluidAudio's LICENSE and NOTICE.
- **Consequences:** Must be decided when the spike recommends a stack that includes FluidAudio.

## ADR-008: Speech stack chosen from spike
- **Date:** 2026-11-29
- **Status:** Accepted (owner, 2026-11-29)
- **Context:** Spike results in `docs/spike/report.md`: pipelines A (Apple-only), B (Apple pass 1 + Silero VAD + Parakeet pass 2), C/C-small (WhisperKit + LocalAgreement-2), replayed at real time on 25 owner dictation clips and 50 LibriSpeech clips, verified offline.
- **Decision:** Pipeline B. Apple `SpeechAnalyzer` provides live hypothesis text; Silero VAD closes utterances; Parakeet TDT 0.6B v3 (FluidAudio) re-transcribes each utterance as confirmed text. Pipeline A is the automatic fallback when the Parakeet model is unavailable. VAD re-transcribe is chosen over LocalAgreement for pass 2.
- **Evidence:** dictation WER B 1.33% vs C 1.77%, C-small 2.65%, A 3.98%; first word p50 0.61 s (B, A) vs 1.94 s (C); release → text p50/p90 0.08/0.10 s (B) vs 0.77/1.13 s (C); bundled model 470 MB (B) vs 1.6 GB (C).
- **Sandbox (resolves ADR-003):** keep App Sandbox, no network entitlement; insert text by pasteboard + synthesized ⌘V only. The AX probe showed the sandbox blocks AX element access (-25204), while paste worked in TextEdit, Safari, Notes, Slack and VS Code.
- **ADR-007 resolution:** option (a). Keep FluidAudio with `traits: []` and `offlineMode = true` at startup. Replace the "no URLSession symbols" CI check with "App Sandbox on + no `network.client` entitlement + offlineMode set".
- **Consequences:** ship FluidAudio (Apache-2.0) and Parakeet weights (CC-BY-4.0, attribution per ADR-005) and Silero weights (MIT); WhisperKit is not shipped. App must warm up Core ML models at first launch and reserve Apple speech assets under its own bundle id with user consent. Revisit sandbox if paste-blocked fields become a real problem.

## ADR-009: Dictation core slice
- **Date:** 2026-11-30
- **Status:** Accepted (owner, 2026-11-30)
- **Context:** First in-app dictation, built on ADR-008 pipeline B. The owner chose a core slice: hotkey, live panel, Apple + Parakeet, paste on stop, first-run setup, bundled models, fallback to Apple-only. Text cleanup (pass 3), history, model import, a settings window and a configurable hotkey get later plans.
- **Decision:**
  - **Hotkey:** ⌃⌥Space through Carbon `RegisterEventHotKey`. Hold to talk is the default; press-to-toggle is selectable in the menu.
    - ⌃⌥Space is also macOS's default "Select next source in Input menu" shortcut (off on the owner's Mac). zclack checks the system shortcut table at launch and shows a warning, with how to turn it off, if that shortcut is enabled.
    - Carbon registration is per hotkey ID. A failed re-register keeps the old hotkey.
  - **Merge (spec §4.2):** word level. Apple's attributed runs time each pass-1 word. A pass-2 segment replaces the pass-1 words whose midpoint lies in the audio pass 2 heard (the padded cut). Segment audio never overlaps, so an exact repeat at a seam is usually a real repeat ("No. No."). Up to 3 repeated tokens are dropped only where two segments' audio touches (a forced cut, or utterances less than 2 × 0.2 s padding apart, where a word can straddle the boundary) and the left segment does not end a sentence. A late silence end that falls at or before a forced cut closes the utterance without sending silence to pass 2. After the stop deadline, the pipeline run is cancelled.
  - **Force-cut:** an utterance open for 20 s is cut at the quietest 20 ms frame in its last 5 s.
  - **Stop:** zclack waits at most 1.5 s for the pipeline; unconfirmed audio keeps its pass-1 text. A new dictation cannot start until the previous pipeline run has ended, because the engines are shared. A hotkey press in that time shows "Finishing the previous dictation…" for 1.5 s, unless the panel is keeping unpasted text.
  - **Failures:** a failed pass-2 segment, or a failed detector, keeps pass-1 text and never stops pass 1. A pass-2 segment with no words (Parakeet returns nothing below its 0.3 s minimum) also keeps its pass-1 text, so a segment Parakeet hears as non-speech keeps Apple's words. If pass 1 fails while listening, the dictation ends and nothing is inserted; any text heard so far stays in the panel with Copy and Dismiss.
  - **Inserted text:** the merged text as is, since Apple and Parakeet already output casing and punctuation. Pass 3 comes later.
  - **Paste details:**
    - Every clipboard write (the pasted text, copy-only text, Copy in the panel, the restore) is kept to this Mac (`prepareForNewContents(with: .currentHostOnly)`), so Universal Clipboard never shares it with the user's other devices. All writes go through `NSPasteboard.writeLocal`, and `check-privacy.sh` fails on any other pasteboard write.
    - The clipboard item is marked `org.nspasteboard.TransientType` and `AutoGeneratedType`.
    - Insertion returns as soon as ⌘V is sent, so the dictation finishes at once. The previous clipboard is restored 1 s later by a timer the inserter owns (cancelling the stop does not cut it short), unless something else changed the clipboard in the meantime. A new insertion (paste or copy-only) first finishes a pending restore, so it never snapshots the previous dictation's text.
    - Clipboard contents marked concealed or transient (for example a password copied from a password manager) are never restored. zclack clears its own text instead, so the password manager's auto-clear still works. Restored items are marked `AutoGeneratedType`.
    - ⌘V uses the key that types "v" in the current keyboard layout (Dvorak and others), not a fixed key code.
    - zclack waits up to 0.5 s for the hotkey's modifiers to be released, then re-checks secure input just before pasting. If the modifiers are still held after 0.5 s, the text is left on the clipboard instead of pasting.
    - Without Accessibility, the text is left on the clipboard (copy-only mode), without the transient marker so the user can paste it. With secure input active, nothing is inserted and the text stays in the panel.
  - **Panel:** the floating panel never takes keyboard focus, so the app you are typing in keeps it. Text that was not pasted (secure input, or an engine failure mid-dictation) stays in the panel with Copy and Dismiss. Copy-only text also stays with Copy and Dismiss, and the panel hides by itself after 10 s.
  - **Models:**
    - Parakeet TDT v3 and Silero VAD are copied into `Contents/Resources/Models` at build time by `Tools/models/stage-models.sh`, which checks every file against the committed `Tools/models/models.sha256`. Staging removes anything not in the manifest.
    - `check-privacy.sh` checks the built app against the same manifest. It fails on any extra file (including `.DS_Store`), on symlinks and on executable bits.
    - The app loads the models read-only from its bundle and never fetches them.
  - **Warm-up and setup:**
    - Engines warm up at launch, and preparation is single-flight (concurrent callers share one run). Dictation is available once Apple's model is ready. Parakeet joins each new dictation once it is ready (the first launch compiles it, about 12–20 s).
    - The setup window opens at launch when something is missing, without waiting for Parakeet, and never while a dictation is running.
    - Accessibility is not required. Without it, zclack works in copy-only mode.
    - When Apple's speech assets are already installed, zclack reserves them under its own bundle id.
  - **Signing:** local builds may sign with a stable self-signed identity (`ZCLACK_SIGN_IDENTITY`) so macOS keeps the microphone and Accessibility grants across rebuilds.
- **Consequences:**
  - The app grows by about 470 MB. Building it needs the owner's local model folder.
  - The privacy check now also covers model integrity.
  - Pressing the hotkey can lose about 0.1–0.2 s of audio before the microphone starts, because the mic is never kept open between dictations.
