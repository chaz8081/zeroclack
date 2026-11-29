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
| Pipeline | Set | Items | WER | First word p50 / p90 (s) | Confirm p50 / p90 (s) | Stop→final p50 / p90 (s) | Cold load (s) | Peak mem Δ (MB) | CPU s / audio s | Ext. CPU s | Model size (MB) |
|---|---|---|---|---|---|---|---|---|---|---|---|
| A | librispeech | 5 | 2.94% | 0.61 / 0.86 | 0.08 / 0.25 | 0.08 / 0.22 | 0.08 | 3 | 0.01 | – | OS-managed |
| B | librispeech | 2 | 30.00% | 0.61 / 0.62 | 0.27 / 0.27 | 0.11 / 0.16 | 20.22 | 52 | 0.12 | – | 0 |
| C-small | librispeech | 2 | 10.00% | 1.68 / 1.71 | 1.36 / 1.56 | 0.34 / 0.44 | 17.79 | 129 | 0.40 | – | 479 |
| C | librispeech | 2 | 5.00% | 2.18 / 2.37 | 1.68 / 1.83 | 0.74 / 0.94 | 76.68 | 349 | 1.18 | – | 1584 |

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

- Apple speech assets are tracked per app identity: after installing via the spike (bundle id dev.zclack.spike), AssetInventory reports "installed" to the spike but "supported" to an unbundled xctest runner. The shipping app must request/reserve assets under its own bundle identity.
- Apple speech process observed during pipeline A: localspeechrecognition (Speech.framework XPC service localspeechrecognition.xpc)

## Recommendation

(filled in Task 18)
