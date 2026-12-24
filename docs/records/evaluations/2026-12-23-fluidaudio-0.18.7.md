# FluidAudio 0.18.5 and 0.18.7

> **Record.** Measurement of 2026-12-23 behind the update of FluidAudio, the library that runs Parakeet, from 0.18.5 to 0.18.7.

- Date: 2026-12-23, macOS 27.2.1 (M4 Max)
- Why: 0.18.5 could lose a phrase or a whole sentence in continuous speech longer than 15 s. 0.18.7 repairs that.

Parakeet hears at most 15 s at a time. zclack cuts speech at a pause, or after 20 s without one. FluidAudio therefore hears a stretch of 15 to 20 s in two windows, and the words were lost where the two meet.

## Method

Release builds of `zclack-spike`, the same except for the FluidAudio version. The long-speech test was run twice, independently, with the same result.

- **Long speech:** `zclack-spike pauses --set librispeech --rules-only --chain 5 --pause 0`. It plays the 50 LibriSpeech clips five in a row, as 10 long dictations with no pause added, through the app's own code (both passes, the merge and the cleanup rules, no AI cleanup), and scores what would be pasted.
- **Single clips:** the same without `--chain 5`.
- **Pass 2 and latency:** `zclack-spike run --pipeline B` in real time, on the owner's 25 dictations and on the LibriSpeech clips. It scores the text of pass 2 alone, so its error rate differs from the one of `pauses`.

## Results

WER is the word error rate.

| Test | Recordings | 0.18.5 | 0.18.7 |
|---|---|---|---|
| Long speech, WER | LibriSpeech, five in a row | 5.98% | **3.28%** |
| Single clips, WER | LibriSpeech | 2.70% | 2.70% |
| Pass 2, WER | The owner's 25 dictations | 1.33% | 1.33% |
| Pass 2, WER | LibriSpeech | 2.51% | 2.51% |
| Speech end to final text, median | The owner's 25 dictations | 0.100 s | 0.099 s |
| Speech end to final text, median | LibriSpeech | 0.231 s | 0.221 s |

Only the long-speech test shows the difference. The earlier evaluations played recordings one at a time or with pauses between them, and did not show the problem. The test is now part of [updating a dependency](../../development.md#make-a-change).

## Limits

- The long speech is LibriSpeech: audiobooks read by many speakers, not the owner's voice and not dictation.
- The clips in a row come from different recordings, so speaker and room change in the middle of a stretch. Some of the remaining errors can come from that.
- Not tried with a live microphone.
