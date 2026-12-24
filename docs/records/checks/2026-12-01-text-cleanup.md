# Owner check: text cleanup (pass 3)

> **Record.** Finished owner check of 2026-12-01, of [ADR-010](../../../DECISIONS.md#adr-010-text-cleanup-pass-3). What is still open is in [open hand checks](../../verification/open-checks.md).

- **Date:** 2026-12-01
- **macOS:** 27.2.1 (Apple Silicon, M4 Max)
- **Commit:** f77b2bb on `cleanup/pass3`
- **Build:** `Tools/ci/build-app.sh`, Release
- **Checklist:** plan Task 10 (`docs/records/plans/2026-11-30-text-cleanup.md`)

## Owner's verdict

"Overall, it hit most of the marks." New lines worked well. Punctuation is serviceable, but could use a little work. The owner still needs to keep an eye on the result to make sure the transcription is accurate and makes sense.

The owner gave an overall verdict rather than a result for each checklist row.

## Findings

- **Spoken line breaks:** "new line" and "new paragraph" worked well (row 5).
- **Numbers spelled out:** numbers were sometimes typed as words ("five" instead of "5"). The recognizers produce that text. Cleanup intentionally never changes a number word into digits: the guard rejects any change to numbers (ADR-010). Turning spoken numbers into digits (inverse text normalization) would need its own deterministic rule.
- **Punctuation:** serviceable, with room to improve. Punctuation comes mostly from Parakeet and Apple. The cleanup rules only fix spacing and capitals, and the AI adjusts punctuation only within the guard's limits.
- **Accuracy needs watching:** the owner still checks the inserted text. This is expected for dictation. No meaning-changing cleanup was reported.

## Follow-ups

- Number formatting: spoken numbers, times, dates and money written as digits, deterministic and tested.
- Punctuation tuning: measure where punctuation goes wrong on owner recordings, then decide between rules, the AI prompt, or the recognizer.
