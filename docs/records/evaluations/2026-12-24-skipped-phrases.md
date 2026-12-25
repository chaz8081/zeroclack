# Phrases that Parakeet skips

> **Record.** Measurement of 2026-12-24 behind ADR-026: Apple's words put back where Parakeet left out a phrase.

- Date: 2026-12-24, macOS 27.2.1 (M4 Max), FluidAudio 0.18.7
- "Before" is `main` with ADR-024 and ADR-025, "after" with ADR-026 as well. Both are release builds of `zclack-spike`, on the same recordings.
- WER is the word error rate of what would be pasted, without AI cleanup.

## Long dictations

`zclack-spike pauses --rules-only --chain 25 --order N`, for N from 1 to 10, with `--pause 0` and `--pause 1.2`: 20 runs for each set. Each run plays all recordings of the set in another order, 25 in a row as one dictation. A skipped phrase is three or more words in a row that were read out and are missing from the text.

| Recordings | | Before | After |
|---|---|---|---|
| LibriSpeech | Skipped phrases | 19 (203 words, longest 35) | 0 |
| | WER, mean | 3.96% | 3.03% |
| | WER, worst run | 6.08% | 4.05% |
| Owner | Skipped phrases | 0 | 0 |
| | WER, mean | 2.42% | 2.42%, the same text |

As in the measurements for ADR-024, the losses showed only in the LibriSpeech chains, where the speaker changes within a dictation. None showed with the owner's voice.

## Words invented by the check of ADR-024

ADR-024 let Parakeet hear the new speech alone after a pause, to notice a phrase lost in the second hearing. In two places Parakeet invented words in that short piece, and the check put them in the text:

- "I think it must have been **a little bit more than a little**"
- "lily plants **Sir, I think that's a good thing.**"

| LibriSpeech, one at a time | Before ADR-024 | With ADR-024 | With ADR-026 |
|---|---|---|---|
| `--pause 2` | 2.41% | 3.09% | 2.41% |

The record for ADR-024 missed this: it measured single recordings only with a pause of 1 s. This time they were measured with 0.7, 1, 1.5, 2 and 3 s. The other pauses gave the same result before and after.

## What got worse

In the chains of 6 that were measured for ADR-024 (`--chain 6 --pause 0 --tail 2.5`), WER went from 3.19% to 3.38%, which is two words: "Villa d'Este" is now "Villadeste". The second hearing wrote it that way, and the check no longer replaces that text. It was still 4.25% before ADR-024.

## Unchanged

- The other chains measured for ADR-024: 2.41%, 2.61% and 2.51%.
- Dictations that end with a word that was not read out there (`zclack-spike endings`, as for ADR-024): 22 of 200 LibriSpeech and 3 of 100 owner dictations. Most are words cut off or misheard, not invented ones.
- Stop to text, 5 of the owner's recordings in real time, two runs each: 0.10 s before and after (means).
