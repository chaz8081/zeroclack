# Talking, pausing, talking again

- Date: 2026-12-23, macOS 27.2 (M4 Max)
- Why: the owner saw repeated words and wrong formatting after a pause. Causes and decision: ADR-020.

`zclack-spike pauses` replays the 25 recordings through the app's own code (`DictationSession`, both passes, the merge, cleanup) with a pause added in the middle of each, filled with the recording's own room noise. It prints what would be pasted.

## Before and after

Rules only, no AI cleanup. WER is the word error rate. F1 covers all punctuation marks. "Repeats" are dictations with an Apple word left next to a pause.

| Pause | WER before | WER after | F1 before | F1 after | Repeats before | Repeats after |
|---|---|---|---|---|---|---|
| none | 1.55% | 1.55% | 95% | 95% | 0 | 0 |
| 0.6 s | 1.99% | 1.77% | 91% | 93% | 1 | 0 |
| 1 s | 4.42% | 2.65% | 76% | 94% | 6 | 0 |
| 2 s | 5.31% | 1.99% | 75% | 90% | 8 | 0 |
| 4 s | 3.98% | 2.43% | 72% | 89% | 6 | 0 |

- **Long dictations** (`--chain 5 --pause 1 --tail 1.2`, 5 recordings in a row): WER 2.88%, F1 85%, no repeats. The remaining errors are mostly at the seams between 15 s segments.
- **Real time with AI cleanup** (`--pause 2 --tail 0.3 --realtime`, five runs at once): no repeats. From stop to text: 0.6 s on average, 0.9 s at most.
- **Restarts and repeats on purpose** (8 sentences in a macOS voice, checked once and not kept): "I want to… I want to say thanks" loses its restart; "Can we ship it today? We can. We can ship it after lunch.", "Yes. Yes, that works" and "No, the meeting is on Wednesday" stay as said.

## Limits

- One speaker, read prompts, added pauses. In a few recordings the pause lands inside a word, and the errors there come from the test.
- Not tried with a live microphone.
