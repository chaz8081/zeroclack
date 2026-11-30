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
- **ADR-007 resolution (proposed):** option (a). Keep FluidAudio with `traits: []` and `offlineMode = true` at startup. Replace the "no URLSession symbols" CI check with "App Sandbox on + no `network.client` entitlement + offlineMode set".
- **Consequences:** ship FluidAudio (Apache-2.0) and Parakeet weights (CC-BY-4.0, attribution per ADR-005) and Silero weights (MIT); WhisperKit is not shipped. App must warm up Core ML models at first launch and reserve Apple speech assets under its own bundle id with user consent. Revisit sandbox if paste-blocked fields become a real problem.
