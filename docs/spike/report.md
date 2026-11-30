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

**Replay.** Fixtures are replayed in 100 ms chunks at 1x real time through a pull-based feed: a chunk is handed to the pipeline no earlier than its audio end time (its deadline), like a microphone delivering buffers. Each pipeline runs in its own fresh process (`run` with several pipelines spawns the spike once per pipeline), so load time, memory and CPU never include another pipeline's models, caches or XPC service instances.

**Reference speech span.** One offline Silero VAD pass (no padding, 256 ms frame resolution) gives each fixture's speech start (first segment start) and speech end (last segment end). Digital silence is appended for this pass only, so a trailing silence shorter than Silero's 0.75 s minimum is not reported as speech. The same span is used for every pipeline. Fixtures with no detectable speech are skipped with a warning and excluded from every column.

**Push-to-talk release.** zclack inserts text when the hotkey is released, so trailing fixture silence would let VAD/endpointing pipelines (A, B) finish inside the silence, hiding post-release latency, and would penalize C, which has no endpointing. Each fixture is therefore cut at speech end + 0.3 s (the release tail), as if the user released the hotkey 0.3 s after the last word.

**Latency.**
- *First word*: speech start to the first event whose text contains a word.
- *Confirm (word-weighted)*: computed by the harness the same way for every pipeline. Each confirmed word is one sample: a confirm event's n words are spread evenly over its audio span, clipped to the reference speech end, and word i's latency is the confirm's wall time minus its estimated end, floored at 0. Empty confirms contribute nothing. This avoids pooling a few large confirms (A, B) against many small ones (C) and does not depend on engine-specific span semantics. p50/p90 are pooled over words.
- *Speech-end→final*: reference speech end to pipeline completion. This is the push-to-talk "release to text" proxy; it includes the 0.3 s release tail by construction.
- *Stop→final*: end of audio feed to pipeline completion.

**Consumer lag.** For each chunk the harness records the pull time minus the chunk's deadline. A pipeline/set is marked "not real-time" if any utterance's maximum lag exceeds 0.3 s, i.e. the pipeline fell behind live audio; its latency numbers are then not representative.

**Errors and empty output.** If a pipeline throws on an utterance, the row records the error and an empty hypothesis (every reference word counts as a deletion) and the set continues. *Errors* counts such rows; *No-text* counts rows that completed but produced no text. Errored rows count toward WER but not latency.

**WER.** References and hypotheses go through the same normalizer: lowercase; punctuation removed (apostrophes inside words kept); integers spelled out as cardinals; times ("3:30" = "three thirty", "8:05" = "eight oh five", "10:00" = "ten", a standalone "o'clock" dropped); ordinals ("18th" = "eighteenth"); currency ("$2,450" = "two thousand four hundred fifty dollars", without doubling a following "dollars"); abbreviations ("Dr." doctor, "Mr." mister, "Mrs." missus, "Ms." miz, "a.m."/"p.m." am/pm); "%" percent, "&" and; hyphens, dashes and slashes split words; letter-digit boundaries split ("mp3" = "mp three"). Years are not special-cased: "2027" matches only digits on both sides.

**CPU and memory.**
- *Load (fresh process)*: pipeline creation plus `prepare()` in a new process. OS-level caches (e.g. compiled Core ML / Neural Engine models) persist across processes, so this is not a cold-boot number.
- *Run CPU s / audio s*: (harness-process CPU during the run phase + CPU of watched external processes during the run phase) / seconds of audio fed. The run phase starts after `prepare()`; load CPU is recorded separately in the results JSON. External processes are matched by exact executable name (default `localspeechrecognition`, Apple's speech XPC service used by A and B pass 1) via `proc_listallpids`/`proc_name`, and measured with `proc_pid_rusage` every 100 ms on a dedicated sampling queue; processes that exit mid-run keep their last-seen CPU. Pre-existing instances that did no measurable work (other apps' instances) are ignored.
- *Peak mem Δ*: peak physical footprint of the harness process (max of 100 ms samples and the kernel's lifetime peak) minus its footprint just before the pipeline was created, so it includes model load.
- *Ext. peak*: sum of the peak physical footprints of the watched external processes that were active. Memory-mapped model files that are not dirty are not part of a footprint.
- Neural Engine work and memory may be partly in system daemons (`aned`, `ANECompilerService`) and are not counted in any column, so pipelines that run mostly on the Neural Engine (notably C with large-v3-turbo) look cheaper in CPU and memory than they are.

**Model size.** On-disk size of third-party models (symlinks resolved, `.cache` download metadata skipped, hard-linked files counted once). A uses only OS-managed Apple assets; B adds Parakeet and Silero to Apple's assets ("N + OS"). "?" means the model manifest could not be read.

**Runs reported.** The table includes only full, real-time runs unless `report --all` is used, which adds runs limited to the first N fixtures ("limit N") or replayed without pacing ("fast"); these are marked and must not be compared with full runs. *Commit* is the short git hash of the code that produced the run ("-dirty" if there were uncommitted changes outside the results).

## Results

<!-- results:start -->
| Pipeline | Set | Items | Errors | No-text | WER | First word p50 / p90 (s) | Confirm (word-weighted) p50 / p90 (s) | Speech-end→final p50 / p90 (s) | Stop→final p50 / p90 (s) | Run CPU s / audio s | Peak mem Δ (MB) | Ext. peak (MB) | Load (fresh process) (s) | Model size (MB) | Commit |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| A (limit 3) | librispeech | 3 | 0 | 0 | 6.25% | 0.62 / 0.62 | 2.87 / 8.33 | 0.35 / 0.38 | 0.09 / 0.17 | 0.05 | 3 | 24 | 0.08 | OS-managed | 52dfce9 |
| B (limit 3) | librispeech | 3 | 0 | 0 | 4.17% | 0.62 / 0.62 | 2.89 / 8.15 | 0.36 / 0.37 | 0.07 / 0.16 | 0.07 | 53 | 27 | 11.92 | 470 + OS | 52dfce9 |
| C-small (limit 3) | librispeech | 3 | 0 | 0 | 8.33% | 1.69 / 1.70 | 1.75 / 2.50 | 0.59 / 0.68 | 0.29 / 0.46 | 0.22 | 239 | 0 | 0.51 | 479 | 52dfce9 |
| C (limit 3) | librispeech | 3 | 0 | 0 | 4.17% | 1.98 / 1.99 | 2.06 / 2.61 | 1.15 / 1.20 | 0.85 / 0.99 | 0.12 | 286 | 0 | 1.11 | 1584 | 52dfce9 |

Runs marked "limit N" cover only the first N fixtures of the set; do not compare them with full runs.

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

(filled in Task 18)

## Notes

- Apple speech assets are tracked per app identity: after installing via the spike (bundle id dev.zclack.spike), AssetInventory reports "installed" to the spike but "supported" to an unbundled xctest runner. The shipping app must request/reserve assets under its own bundle identity.
- Apple speech process observed during pipeline A: localspeechrecognition (Speech.framework XPC service localspeechrecognition.xpc)

## Recommendation

(filled in Task 18)
