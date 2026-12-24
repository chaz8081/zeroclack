# Confirmation latency (Silero minimum silence)

> **Record.** Measurement of 2026-12-01 behind [ADR-013](../../../DECISIONS.md#adr-013-confirmation-latency-and-cross-pause-restarts).

- Date: 2026-12-01
- macOS: 27.2.1 (Apple Silicon, M4 Max), Xcode 27.2
- Backlog item 6. Decision: ADR-013 in `DECISIONS.md`.
- Why: text turns from gray (pass 1) to confirmed (pass 2) about 0.77 s after the speaker pauses.
  Pass 2 only starts when Silero VAD closes the utterance, and it does so after its minimum
  silence (`SileroUtteranceDetector`, 0.5 s). Measured from where the speaker stopped, including
  Parakeet's transcription, it is 0.93 s p50 / 1.01 s p90 (table below).

## How Silero counts silence

FluidAudio's Silero model reads audio in windows of 4,096 samples (256 ms). An utterance ends
when the first window below the silence threshold is followed by enough further windows to cover
the minimum silence: ⌈minSilence / 0.256⌉ more windows. So the setting acts in steps of 256 ms:

| `minSilence` (s) | Windows after the first silent one | Silence needed (s) |
|---|---|---|
| 0.257 to 0.512 (0.3, 0.35, 0.4, 0.5) | 2 | about 0.77 |
| 0.01 to 0.256 (0.25) | 1 | about 0.51 |
| 0 | 0 | about 0.26 |

0.3, 0.35, 0.4 and 0.5 are the same setting: they cut at exactly the same windows. The 0.3 run
below confirms it (identical segments and text to 0.5). The only faster settings are one window
(0.25) and zero windows (0).

## Method

`zclack-spike run --pipeline B --set dictation [--pause 0.8] [--min-silence S]` (new option; the
default is the app's value) on the owner's 25 recordings, replayed in real time, then
`zclack-spike confirm-latency FILE...` (new command) and `zclack-spike punctuation --results FILE`.

- **Recorded:** the fixtures as recorded. Each is one sentence or two, read without long pauses,
  so every split here is a split at a natural pause (a breath, a comma).
- **Pause:** the same with 0.8 s of silence inserted at the quietest 80 ms of the middle third of
  the speech (as in `2026-12-01-punctuation.md`), like a thinking pause mid-sentence.
- **Pause→confirm:** from the start of the inserted silence (where the speaker stopped) to the
  moment the segment that ends there is confirmed: how long the text before a pause stays gray.
  It includes Parakeet's transcription time. New field `pauseConfirm` in the results.
- **Speech-end→final:** the release-to-text latency, as in the spike report.
- **False breaks:** the hypothesis ends a sentence where the reference does not
  (`zclack-spike punctuation`, final text after the rules and the model).

## Results

All runs on top of 388a6a6 (with the new spike options; the app code was unchanged), pipeline B,
25 recordings. The 0.3 row stands for 0.3, 0.35, 0.4 and 0.5 (same windows). False breaks are
counted in the final text (rules + AI), as in `2026-12-01-punctuation.md`.

| Input | `minSilence` (s) | WER | Segments | Cut at the pause | Pause→confirm p50 / p90 (s) | Speech-end→final p50 / p90 (s) | False breaks (at seams) |
|---|---|---|---|---|---|---|---|
| Recorded | 0.5 (current) | 1.33% | 25 | – | – | 0.10 / 0.29 | 1 (0) |
| Recorded | 0.3 | 1.33% | 25 | – | – | 0.11 / 0.29 | 1 (0) |
| Recorded | 0.25 | 1.33% | 25 | – | – | 0.08 / 0.27 | 1 (0) |
| Recorded | 0 | 2.88% | 30 | – | – | 0.11 / 0.28 | not run (WER fails) |
| 0.8 s pause | 0.5 (current) | 2.65% | 39 | 14 of 25 | 0.93 / 1.01 | 0.10 / 0.25 | 3 (1) |
| 0.8 s pause | 0.3 | 2.65% | 39 | 14 of 25 | 0.92 / 1.00 | 0.09 / 0.24 | 3 (1): same text as 0.5 |
| 0.8 s pause | 0.25 | 4.20% | 50 | 25 of 25 | 0.74 / 0.86 | 0.12 / 0.25 | 6 (5) |
| 0.8 s pause | 0 | 3.54% | 51 | 25 of 25 | 0.50 / 0.66 | 0.11 / 0.25 | not run (WER fails) |
| 1.2 s pause | 0.5 (current) | 5.31% | 49 | 25 of 25 | 1.00 / 1.16 | 0.11 / 0.24 | 6 (5) |
| 1.2 s pause | 0.25 | 5.31% | 49 | 25 of 25 | 0.74 / 0.85 | 0.09 / 0.24 | 6 (5) |

What the numbers say:

- **0.3–0.5 change nothing.** Same segments and the same text in every recording, as the window
  arithmetic predicts.
- **0.25 confirms about 0.26 s sooner at the same seams.** On the 14 utterances that both 0.5 and
  0.25 cut at the 0.8 s pause, the text is identical and the confirm comes 0.17–0.33 s earlier
  (median 0.27 s: 0.93 → 0.71 s). With a 1.2 s pause both cut every utterance at the same place,
  and WER and punctuation are identical (5.31%, 6 false breaks each); only the latency differs
  (1.00 → 0.74 s p50).
- **0.25's cost is more seams.** Every pause of about 0.51–0.77 s becomes a seam. The recordings,
  read without hesitation, have none, so the recorded set is unchanged. But a 0.8 s pause is cut
  by 0.25 in all 25 recordings and by 0.5 in only 14 (it is just over 0.5's three windows, so it
  depends on where the windows fall). The 11 extra seams cost WER (+1.55 pp, mostly the splice
  artifacts of the synthetic pause, d11 "4417" → "44417") and 3 more false breaks: d06 "smaller. /
  Functions", d12 "printer paper. / Two packs", d18 "on device. / Uses". None of them starts with a
  conjunction, so the seam join cannot fix them. In real dictation, a 0.5–0.77 s pause in the
  middle of a sentence is common ("I think we should… move it"), so this is the cost that would
  show up.
- **0 splits natural speech.** 4 recordings split at breaths or commas ("We visited. / Javik,
  Copenhagen and Tallinn…", "a notebook in / And the signed…"); WER more than doubles (1.33% →
  2.88%).
- Release → text (speech-end→final) does not depend on the setting: at release the last segment
  is closed by the stop, not by silence.

## Decision

**Keep 0.5 s (two windows, about 0.77 s of silence).** The criteria were: WER no worse than
+0.2 pp and false breaks no higher than now (3 in the pause test). 0 fails WER on the recorded
set. 0.25 keeps the recorded set unchanged and is 0.26 s faster at a pause, but in the pause test
it fails both criteria (WER 4.20% vs 2.65%, 6 false breaks vs 3), because it turns more pauses
into seams. There is no value between 0.25 and 0.3 that behaves differently: the setting moves in
256 ms steps.

`minSilence` is now one constant (`SileroUtteranceDetector.defaultMinSilence`), passed through
`EngineHub(minSilence:)` and `zclack-spike run --min-silence`, so trying 0.25 is a one-line change
(or a future setting). It would be worth revisiting together with a fix for non-conjunction seams,
for example letting the AI step see the end of the previous segment.

Results kept in `docs/spike/results/`: the 0.5 runs. `B__dictation.json` was re-run warm at
e2299e0 (the first run loaded Parakeet cold); that commit already contains the restart rule of
ADR-013, which `run` does not use, so the text is the same as in the table. `B__dictation__pause.json`
is the 388a6a6 run in the table. The other runs are not committed.
