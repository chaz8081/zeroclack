# zclack Spike Report

> **Record.** The comparison of 2026-11-29 that chose the speech stack ([ADR-008](../../DECISIONS.md#adr-008-speech-stack-chosen-from-spike)). `zclack-spike report` rewrites the results table in place. Later measurements are in [docs/records/evaluations](../records/evaluations/).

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

**Replay.** Fixtures are replayed in 100 ms chunks at 1x real time through a pull-based feed: a chunk is handed to the pipeline no earlier than its audio end time (its deadline), like a microphone delivering buffers. Each pipeline runs in its own fresh process (`run` with several pipelines spawns the spike once per pipeline), so load time, memory and CPU never include another pipeline's models, caches or XPC service instances.

**Reference speech span.** One offline Silero VAD pass (no padding, 256 ms frame resolution) gives each fixture's speech start (first segment start) and speech end (last segment end). Digital silence is appended for this pass only, so a trailing silence shorter than Silero's 0.75 s minimum is not reported as speech. The same span is used for every pipeline. Fixtures with no detectable speech are skipped with a warning and excluded from every column.

**Push-to-talk release.** zclack inserts text when the hotkey is released, so trailing fixture silence would let VAD/endpointing pipelines (A, B) finish inside the silence, hiding post-release latency, and would penalize C, which has no endpointing. Each fixture is therefore cut at speech end + 0.3 s (the release tail), as if the user released the hotkey 0.3 s after the last word.

**Latency.**
- *First word*: speech start to the first event whose text contains a word.
- *Confirm (word-weighted)*: computed by the harness the same way for every pipeline. Each confirmed word is one sample: a confirm event's n words are spread evenly over its audio span, clipped to the reference speech end, and word i's latency is the confirm's wall time minus its estimated end, floored at 0. Empty confirms contribute nothing. This avoids pooling a few large confirms (A, B) against many small ones (C) and does not depend on engine-specific span semantics. p50/p90 are pooled over words.
- *Speech-end→final*: reference speech end to pipeline completion. It includes whatever audio followed speech, up to the 0.3 s release tail.
- *Stop→final*: end of audio feed to pipeline completion. **This is the primary push-to-talk latency ("release → text")**, because in the app, audio stops when the hotkey is released.

**Effective release tail (measured).** The cut is at min(file end, speech end + 0.3 s), so a recording that ends sooner gets a shorter tail. The owner's dictation recordings end at the Enter keystroke that stopped each take, and Silero counts that click as speech. As a result the reference speech end equals the file end for 24 of 25 dictation clips (median effective tail 0.00 s). On LibriSpeech the median is 0.09 s, and 10 of 50 clips have the full 0.3 s. Speech-end→final is therefore close to stop→final on the dictation set. This is realistic (users release right after speaking), and the audio is identical for every pipeline, so the comparison stays fair.

**Consumer lag.** For each chunk the harness records the pull time minus the chunk's deadline. A pipeline/set is marked "not real-time" if any utterance's maximum lag exceeds 0.3 s, i.e. the pipeline fell behind live audio; its latency numbers are then not representative.

**Errors and empty output.** If a pipeline throws on an utterance, the row records the error and an empty hypothesis (every reference word counts as a deletion) and the set continues. *Errors* counts such rows; *No-text* counts rows that completed but produced no text. Errored rows count toward WER but not latency.

**WER.** References and hypotheses go through the same normalizer: lowercase; punctuation removed (apostrophes inside words kept); integers spelled out as cardinals; times ("3:30" = "three thirty", "8:05" = "eight oh five", "10:00" = "ten", a standalone "o'clock" dropped); ordinals ("18th" = "eighteenth"); currency ("$2,450" = "two thousand four hundred fifty dollars", without doubling a following "dollars"); abbreviations ("Dr." doctor, "Mr." mister, "Mrs." missus, "Ms." miz, "a.m."/"p.m." am/pm); "%" percent, "&" and; hyphens, dashes and slashes split words; letter-digit boundaries split ("mp3" = "mp three"). Years are not special-cased: "2027" matches only digits on both sides.

**CPU and memory.**
- *Load (fresh process)*: pipeline creation plus `prepare()` in a new process. OS-level caches (e.g. compiled Core ML / Neural Engine models) persist across processes, so this is not a cold-boot number.
- *Run CPU s / audio s*: (harness-process CPU during the run phase + CPU of watched external processes during the run phase) / seconds of audio fed. The run phase starts after `prepare()`; load CPU is recorded separately in the results JSON. External processes are matched by exact executable name (default `localspeechrecognition`, Apple's speech XPC service used by A and B pass 1) via `proc_listallpids`/`proc_name`, and measured with `proc_pid_rusage` every 100 ms on a dedicated sampling queue; processes that exit mid-run keep their last-seen CPU. Pre-existing instances that did no measurable work (other apps' instances) are ignored.
- *Peak mem Δ*: peak physical footprint of the harness process (max of 100 ms samples and the kernel's lifetime peak) minus its footprint just before the pipeline was created, so it includes model load.
- *Ext. peak*: sum of the peak physical footprints of the watched external processes that were active. Memory-mapped model files that are not dirty are not part of a footprint.
- Neural Engine work and memory may be partly in system daemons (`aned`, `ANECompilerService`) and are not counted in any column, so pipelines that run mostly on the Neural Engine (notably C with large-v3-turbo) look cheaper in CPU and memory than they are.

**Model size.** On-disk size of third-party models (symlinks resolved, `.cache` download metadata skipped, hard-linked files counted once). A uses only OS-managed Apple assets; B adds Parakeet and Silero to Apple's assets ("N + OS"). "?" means the model manifest could not be read. Sizes are in MiB (2^20 bytes). The bundled models (`Tools/models/models.sha256`) are about 462 MiB; the B librispeech row is an older run (a5378a7) that still counted 470, including files since removed from the local model folder (not re-run).

**Runs reported.** The table includes only full, real-time runs unless `report --all` is used, which adds runs limited to the first N fixtures ("limit N") or replayed without pacing ("fast"); these are marked and must not be compared with full runs. *Commit* is the short git hash of the code that produced the run ("-dirty" if there were uncommitted changes outside the results).

## Results

<!-- results:start -->
| Pipeline | Set | Items | Errors | No-text | WER | First word p50 / p90 (s) | Confirm (word-weighted) p50 / p90 (s) | Speech-end→final p50 / p90 (s) | Stop→final p50 / p90 (s) | Run CPU s / audio s | Peak mem Δ (MB) | Ext. peak (MB) | Load (fresh process) (s) | Model size (MB) | Commit |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| A | dictation | 25 | 0 | 0 | 3.98% | 0.61 / 1.40 | 2.44 / 5.35 | 0.11 / 0.29 | 0.09 / 0.11 | 0.04 | 3 | 19 | 0.10 | OS-managed | d46acdf |
| A | librispeech | 50 | 0 | 0 | 2.12% | 0.86 / 1.50 | 3.92 / 12.41 | 0.22 / 0.41 | 0.07 / 0.23 | 0.05 | 3 | 32 | 0.09 | OS-managed | a5378a7 |
| B | dictation | 25 | 0 | 0 | 1.33% | 0.61 / 1.40 | 2.85 / 5.56 | 0.10 / 0.29 | 0.08 / 0.11 | 0.05 | 32 | 21 | 0.17 | 462 + OS | 5289f81 |
| B | librispeech | 50 | 0 | 0 | 2.51% | 0.87 / 1.50 | 3.99 / 13.11 | 0.22 / 0.40 | 0.08 / 0.23 | 0.06 | 31 | 29 | 0.16 | 470 + OS | a5378a7-dirty |
| C-small | dictation | 25 | 0 | 0 | 2.65% | 1.67 / 1.69 | 1.71 / 2.44 | 0.43 / 0.68 | 0.33 / 0.62 | 0.18 | 242 | 0 | 0.51 | 479 | bf20722 |
| C-small | librispeech | 50 | 0 | 0 | 2.99% | 1.92 / 2.18 | 1.77 / 2.58 | 0.47 / 0.86 | 0.34 / 0.60 | 0.22 | 242 | 0 | 0.55 | 479 | d46acdf |
| C | dictation | 25 | 0 | 0 | 1.77% | 1.94 / 1.97 | 1.96 / 2.53 | 0.85 / 1.17 | 0.77 / 1.13 | 0.10 | 283 | 0 | 1.06 | 1584 | bf20722 |
| C | librispeech | 50 | 0 | 0 | 2.03% | 2.19 / 2.48 | 2.06 / 2.73 | 0.80 / 1.25 | 0.68 / 1.04 | 0.11 | 277 | 3 | 1.12 | 1584 | d46acdf |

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

Two ad-hoc signed builds of `Tools/axprobe`, identical except for the App Sandbox entitlement, were launched with `open` (so each is its own TCC client) and granted Accessibility. Each round: read the system-wide focused element and set its selected text to `[zclack AX n]` (AX path), then put `[zclack paste n]` on the pasteboard, post ⌘V with `CGEvent`, and restore the pasteboard (paste path). Logs: `/tmp/axprobe-*.log` (not committed).

| Build | `AXIsProcessTrusted` after grant | AX: copy focused element | AX: set selected text | ⌘V paste via CGEvent |
|---|---|---|---|---|
| Sandboxed | true | fails every round, `kAXErrorCannotComplete` (-25204) | never reached | text appeared in every round (owner observation) |
| Unsandboxed | true | succeeds (rounds 2–5); round 1 fails with -25204 | `success` | posted; owner saw inconsistent results |

Findings:
- **App Sandbox blocks the AX insertion path even with Accessibility granted.** The sandboxed process is trusted, but every attempt to read another app's focused element fails with -25204. This is a sandbox restriction, not a per-app quirk: the call fails before any target app is involved.
- **Synthesized ⌘V works from the sandbox** once Accessibility is granted. A sandboxed zclack can insert text only through the pasteboard + ⌘V path.
- **Unsandboxed, both paths run.** The AX set and the paste both fire in rounds 2–5, so each round tries to insert twice. That likely explains the "inconsistent" observation: the AX insert and the paste land at the cursor in quick succession, and the order and result vary by app. The first AX call after launch fails (-25204) in both unsandboxed runs; the shipping inserter should retry once after a short delay or warm up AX at launch.
- **Per-app coverage:** the owner switched through TextEdit, Safari, Notes, Slack and VS Code in each run. The "Frontmost app" lines in the logs are stale and should be ignored: the probe blocks its main thread with `Thread.sleep` and never runs the main run loop, so `NSWorkspace.frontmostApplication` keeps its round-1 value. So paste worked in all five apps from the sandbox, and the unsandboxed AX set reported `success` in Safari, Notes, Slack and VS Code (rounds 2–5). Whether the AX text actually appeared in each app is not confirmed, because both insertion paths fired in the same round.

Implication for ADR-003: keeping App Sandbox means paste-only insertion. The paste path briefly replaces the clipboard and restores it, and fails in apps or fields that block paste. Dropping the sandbox enables AX insertion with paste as the fallback, at the cost of enforcing "no networking" through CI binary checks instead of the missing network entitlement.

## Offline verification

On 2026-11-29 the owner turned off Wi-Fi, unplugged Ethernet, confirmed that `curl https://huggingface.co` failed, and ran `zclack-spike run --pipeline all --set dictation --limit 3` (log: `/tmp/zclack-offline.log`, results `*__dictation__limit3.*`). All four pipelines loaded their models and finished all three clips with exit status 0. Transcripts matched the online runs of the same clips. No pipeline needs the network at run time: Apple assets were already installed, FluidAudio ran with `offlineMode = true`, and WhisperKit loaded a local model folder and tokenizer.

## Notes

- Apple speech assets are tracked per app identity: after installing via the spike (bundle id dev.zclack.spike), AssetInventory reports "installed" to the spike but "supported" to an unbundled xctest runner. The shipping app must request/reserve assets under its own bundle identity.
- Apple speech process observed during pipeline A: localspeechrecognition (Speech.framework XPC service localspeechrecognition.xpc)

## Dictation error analysis

452 reference words. Errors: A 18, B 6, C 8, C-small 12.
- **Shared by all pipelines (reading differed from the prompt text):** "dropped *by* about" (d03), "sourdough" without "bread" (d20), and the name Oluwaseun (d13). These do not affect the ranking.
- **A (Apple):** most extra errors are rare words and technical terms: "Reig, Javik" / "Talin" for Reykjavik/Tallinn, "get rebase" for git rebase, "expris" for expiry, "B-Crypt" / "the slow algorithm". There are also two formatting choices: "330" for 3:30 and "6.45 p.m.". Two A errors ("68°", "72°") are a normalizer gap, because "°" is not mapped to "degrees". Corrected, A is 16/452 = 3.5%.
- **B (Apple + Parakeet):** "looked" for look, "expri" for expiry, "Rejjavik", plus the shared errors. Parakeet writes numbers as words in some places ("three thirty"), which the normalizer handles.
- **C / C-small (WhisperKit):** spacing artifacts around punctuation: "6 :45 p .m.", "8 :00", "$2 ,450", "15 %", "one -on -one". These would be inserted verbatim, so they count as real output defects. C-small also dropped "4417" (d11).
- **Caveat:** 25 clips from one speaker. The B vs C difference (6 vs 8 words) is within noise. A's deficit on rare words is consistent across clips.

## Recommendation

**Speech stack: pipeline B. Apple `SpeechAnalyzer` streams the live gray text (pass 1), Silero VAD closes each utterance, and Parakeet TDT 0.6B v3 (FluidAudio) re-transcribes it as confirmed text (pass 2).**

Decided by the selection rule in the plan:
1. Lowest dictation-set WER: **B, 1.33%** (C 1.77%, C-small 2.65%, A 3.98%). B's release → text (stop→final) p90 is 0.10 s, well under the 1.5 s cap.
2. Within 1 percentage point of B, only C (1.77%) qualifies. B wins the tie-break on first word: 0.61 s vs 1.94 s p50.

Supporting evidence:
- **Feel:** B's live text appears as fast as Apple's (first word p50 0.61 s on dictation), because pass 1 *is* Apple. Final text arrives about 0.1 s after release (p50 0.08 s, p90 0.10 s). C needs 0.77 / 1.13 s.
- **Accuracy:** best on the target use case (the owner's dictation, technical terms and names). On read audiobook speech (LibriSpeech) all four are within 1 point: A 2.12%, B 2.51%, C 2.03%, C-small 2.99%.
- **Cost:** about 0.06 CPU-seconds per audio second including Apple's XPC service, about 31 MB of in-process memory (Neural Engine memory not counted), and about 462 MiB of bundled models (ADR-004). C would bundle 1.6 GB and output spacing artifacts.
- **Offline:** verified with networking off.
- **Fallback:** pipeline A uses the same code path minus pass 2. If the Parakeet model is missing or fails its hash check, zclack degrades to Apple-only text (spec §5.2) at 3.5–4% WER.

**Sandbox: keep App Sandbox with no network entitlement, and insert text by paste only (pasteboard + synthesized ⌘V, restoring the clipboard afterward).** The probe shows that the sandbox blocks AX insertion (-25204), while paste worked in TextEdit, Safari, Notes, Slack and VS Code. This keeps the strongest verifiable privacy guarantee: the OS denies sockets. AX insertion remains a later option that requires dropping the sandbox (ADR-003 path b). Revisit only if paste-blocked fields matter in practice.

**ADR-007 (FluidAudio networking code):** with the sandbox kept and no `network.client` entitlement, FluidAudio's downloader cannot open connections even if called. Recommend option (a) for the MVP: keep FluidAudio, set `offlineMode = true` at startup, and change the CI check from "no URLSession symbols" to "no network entitlement + App Sandbox enabled + offlineMode set". Vendoring the ASR/VAD sources (option b) stays possible later.

**Risks and what to measure next:**
- Small single-speaker test set. Add more speakers and noisier rooms before release.
- Silero's end-of-utterance lag (minimum silence 0.5 s, effectively about 0.77 s) only affects mid-dictation confirm latency, not release → text. Tune it during pass-2 implementation.
- Parakeet's first-ever load compiles Core ML models (about 12–20 s once per machine). The app must warm up at install or first launch, not on the first dictation.
- Neural Engine memory and power were not measured. The optional `powermetrics` step was not run.
- Apple speech assets are tracked per app identity. zclack must install and reserve en-US assets under its own bundle ID (with consent).
- Normalizer: add "°" → "degrees".
