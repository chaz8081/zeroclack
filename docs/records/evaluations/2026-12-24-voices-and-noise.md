# Other voices and a noisy room

> **Record.** Measurement of 2026-12-24: error rate for each LibriSpeech reader, and with other people talking in the background.

With other people talking, zclack gets much worse. At 5 dB below the speaker, 9 to 20 of every 100 words are wrong (1.3 to 3.1 without noise), and at 10 dB and 5 dB the voice detection finds no pauses at all. Single readers differ too: 7 of 38 are above 5% without any noise, on very little text each.

- Date: 2026-12-24, macOS 27.2.1 (M4 Max), FluidAudio 0.18.7, release build of `zclack-spike` at `c3bf243`
- Not paced in real time. This gives word error rates and says nothing about speed.
- WER is the word error rate of what would be pasted, without AI cleanup, unless a column says otherwise.
- The sets: 50 LibriSpeech clips from 38 readers (1036 words), and the owner's 25 recordings (452 words).

```bash
ZCLACK_FIXTURES=<main checkout>/Tests/fixtures xcrun swift run -c release --package-path Tools/spike \
  zclack-spike voices --set librispeech --set dictation --snr 20 --snr 10 --snr 5 [--chain 5] [--seed 2]
```

## The noise

Six other LibriSpeech readers talk at once, each equally loud, never a reader of the recording itself. The ratio (SNR) compares the speaker's level between first and last word with the level of the six together, over the whole recording. The noise is added to the file: there is no real room, no echo and no second microphone effect, and a person does not raise their voice against it. The owner's recordings keep their own room sound underneath.

Each run was made with three seeds, which choose the six readers and where they start. Tables give seed 1, then the range of the three. Without noise all three gave the same text.

## One recording at a time

| Set | Noise | Pasted, seed 1 | Pasted, range | Parakeet alone, range | Apple alone, range |
|---|---|---|---|---|---|
| LibriSpeech | none | 2.70% (28/1036) | | 2.70% | 2.12% |
| | 20 dB | 3.19% (33/1036) | 2.8–3.2% | 2.7–3.9% | 2.9–3.3% |
| | 10 dB | 4.05% (42/1036) | 4.1–5.1% | 4.9–8.0% | 5.4–7.2% |
| | 5 dB | 10.14% (105/1036) | 10.1–12.3% | 11.5–12.9% | 18.2–21.2% |
| Owner | none | 1.55% (7/452) | | 1.33% | 3.98% |
| | 20 dB | 2.21% (10/452) | 2.2–4.7% | 2.4–3.8% | 3.1–4.2% |
| | 10 dB | 2.21% (10/452) | 2.2–4.2% | 2.9–3.3% | 5.5–10.2% |
| | 5 dB | 9.29% (42/452) | 9.3–13.7% | 8.6–11.7% | 29.7–31.9% |

## Five recordings in a row

`--chain 5` makes one dictation of five recordings, so the voice detection has pauses to find.

| Set | Noise | Pasted, seed 1 | Pasted, range | Utterance ends found, 3 seeds |
|---|---|---|---|---|
| LibriSpeech, 10 dictations | none | 3.09% (32/1036) | | 19 |
| | 20 dB | 3.09% (32/1036) | 2.7–3.3% | 17, 15, 14 |
| | 10 dB | 6.56% (68/1036) | 6.0–6.7% | 10, 10, 10 |
| | 5 dB | 15.64% (162/1036) | 15.6–19.8% | 10, 10, 10 |
| Owner, 5 dictations | none | 1.33% (6/452) | | 12 |
| | 20 dB | 2.21% (10/452) | 2.0–2.4% | 11, 10, 9 |
| | 10 dB | 3.32% (15/452) | 3.3% | 5, 5, 5 |
| | 5 dB | 9.96% (45/452) | 10.0–13.5% | 5, 5, 5 |

The count includes the end of each dictation. So at 10 dB and 5 dB, only the end is left: no pause inside a dictation was found. Pieces are then cut at 20 s or at the stop, wherever the sentence is.

## Words from the background

zclack does write words of the people in the background. Counted here: two or more words in a row that a background reader said and the speaker did not. The count is a rough one. It misses single words, and it found 2 words by chance in the LibriSpeech chains without noise, none elsewhere.

| Words, seeds 1, 2, 3 | 20 dB | 10 dB | 5 dB |
|---|---|---|---|
| LibriSpeech, one at a time | 0, 2, 0 | 0, 2, 0 | 2, 6, 8 |
| LibriSpeech, five in a row | 0, 0, 0 | 4, 0, 0 | 11, 7, 6 |
| Owner, one at a time | 0, 0, 2 | 0, 3, 2 | 4, 10, 0 |
| Owner, five in a row | 0, 0, 0 | 0, 0, 2 | 0, 0, 7 |

For example, at 5 dB "you do me a great honour" was pasted as "there was no", which a background reader said.

Most errors at 5 dB are wrong words, not added ones. In the LibriSpeech chains up to 68 of 1036 words were missing.

## Each reader

Without noise, what would be pasted. 26 readers have one clip and 12 have two.

The median reader has no errors, and 23 of 38 have none. 7 are above 5%, one above 20%.

| Reader | Clips | Errors / words | WER | What went wrong |
|---|---|---|---|---|
| 3575 | 1 | 1 / 3 | 33% | "sixteenth" written "16": writing, not hearing |
| 3729 | 1 | 1 / 6 | 17% | "honour" written "honor": spelling |
| 8224 | 1 | 6 / 44 | 14% | names (Atholemen, MacDonalds, Argyle's), "reenforcements", one added "the" |
| 4446 | 2 | 2 / 24 | 8% | "d'Este" written "deste", one added "and" |
| 61 | 2 | 4 / 48 | 8% | apostrophes ("Robin's"), the name Warrenton |
| 1580 | 2 | 1 / 15 | 7% | the name Soames heard as "psalmes" |
| 2094 | 1 | 2 / 35 | 6% | the names Whittaw and Treddleston |

In these seven, the errors are names, spelling, the way numbers are written, and short clips where one word is a large share. Nothing here shows a reader whom zclack understands badly. It can't show one either: see Limits.

With noise, readers differ more:

| Noise | Median reader, seeds 1, 2, 3 | Above 5% | Above 20% |
|---|---|---|---|
| none | 0% | 7 | 1 |
| 20 dB | 0, 0, 0% | 8, 7, 7 | 2, 1, 1 |
| 10 dB | 1.3, 3.0, 2.2% | 11, 13, 14 | 2, 5, 3 |
| 5 dB | 6.1, 11.5, 7.0% | 20, 25, 25 | 7, 9, 7 |

## What looks bad for zclack

- The published 1.33% holds only for a quiet room. With talk at 5 dB the owner's own error rate is 6 to 9 times as high.
- The published number is Parakeet alone on recordings cut shortly after the last word. What would be pasted from the whole recordings is 1.55% (one word more).
- At 5 dB on the owner's voice, what would be pasted was worse than Parakeet alone in 5 of 6 runs. Apple alone is at about 30% there, and zclack still takes some of its words. That this is the cause is a likely reading, not measured. On LibriSpeech, pasted was better than Parakeet alone at 10 dB and 5 dB.
- LibriSpeech without noise: Apple alone (2.12%) is better than what zclack pastes (2.70%).

## Limits

- One or two clips for each reader, often a few words. A reader's rate says little: one word moves it by 2 to 33 points. Do not rank readers by it.
- LibriSpeech is people reading books aloud in English. The clips carry no information on accent, and none was judged by ear. This says nothing about dictation by other people. [Record another voice](../../verification/record-another-voice.md) is the way to measure that.
- The stored results in `docs/spike/results` were not used for the table: they hold Parakeet's text, not what is pasted, and are older. Parakeet alone now gives 2.70% against 2.51% then; the words differ in 3 of 50 clips.
- The noise is added talk only. Fans, keyboards, music, echo and a distant microphone were not measured.
- Speed was not measured. Without pauses, more speech may wait for the stop, so the text could take longer to appear.
- The background comes from the same 38 readers as the LibriSpeech set.

The texts for LibriSpeech are in `docs/spike/results/voices__librispeech.json` and `voices__librispeech__chain5.json` (seed 1). Texts from recorded voices stay under `build/`.
