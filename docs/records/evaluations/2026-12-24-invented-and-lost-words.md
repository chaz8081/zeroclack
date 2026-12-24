# Invented and lost words

> **Record.** Measurement of 2026-12-24 behind ADR-024: words nobody said, and sentences that disappeared.

- Date: 2026-12-24, macOS 27.2.1 (M4 Max), FluidAudio 0.18.7
- "Before" is the code without ADR-024, "after" with it. Both are release builds of `zclack-spike`, on the same recordings.

## Words invented at the end

`zclack-spike endings --tail 0.8` builds dictations that end 18.5, 19.5, 20 and 20.5 s after they began: 100 from the owner's 25 recordings and 200 from the 50 LibriSpeech clips. Counted: dictations that end with "Yeah.", "Oh." or "Haha." though nobody said it.

| Ending at | Before | After |
|---|---|---|
| 18.5 s | 1 | 1 |
| 19.5 s | 5 | 0 |
| 20 s | 8 | 0 |
| 20.5 s | 2 | 0 |

- In all the "before" runs, every rest shorter than 1 s that pass 2 heard after a forced cut became "Yeah." or "Oh.". None held a real word.
- The one that is left ("Haha.") has another cause: it does not come from a rest after a cut.

## Sentences lost in a second hearing

`zclack-spike pauses --rules-only`, with several recordings in a row as one dictation. WER is the word error rate of what would be pasted.

| Recordings | Dictations | WER before | WER after |
|---|---|---|---|
| LibriSpeech, `--chain 4 --pause 2 --tail 1.2` | 13 | 3.38% | 2.41% |
| LibriSpeech, `--chain 5 --pause 0 --tail 0.6` | 10 | 3.28% | 2.61% |
| LibriSpeech, `--chain 5 --pause 1 --tail 0.6` | 10 | 2.51% | 2.51% |
| LibriSpeech, `--chain 6 --pause 0 --tail 2.5` | 9 | 4.25% | 3.19% |
| LibriSpeech, one at a time, `--pause 1` | 50 | 2.41% | 2.41% |
| Owner, chains of 4, 5 and 6 with the same pauses | 22 | 2.43–3.32% | the same |
| Owner, one at a time, `--pause 1` | 25 | 2.65% | 2.65% |

The losses showed only in the LibriSpeech chains, where the speaker changes within a dictation. None showed with the owner's voice, so this repair protects against something rare.

## Words added by the AI cleanup

- The review saw 2 answers with added words in 410 calls. Both are now tests of `CleanupGuard`, and rejected.
- `zclack-spike cleanup` on 46 texts: the model's 3 useful edits were still accepted, and nothing was rejected for added words.

## Time

Stop to text, without AI cleanup, 5 of the owner's recordings in real time with a pause of 1 s, two runs each: 0.09 s before, 0.12 s after (means); slowest 0.11 s and 0.13 s.
