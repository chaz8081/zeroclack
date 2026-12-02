# Punctuation evaluation

- Date: 2026-12-01
- macOS: 27.2.1 (Apple Silicon, M4 Max), Apple Intelligence available (on-device model)
- Base: `main` at 109f952 (text cleanup, ADR-010)
- Why: the owner's check (`docs/verification/2026-12-01-cleanup.md`) found punctuation
  "serviceable, but could use a little work". This report measures where it goes wrong.

## How it is measured

`zclack-spike punctuation [--results FILE] [--rules-only]` scores punctuation against the
references in `Tests/fixtures/dictation/manifest.json` (`PunctuationScore` in ZclackCore, unit
tested):

- Words are aligned as for WER (normalized, so "3:30" matches "three thirty" and "$2,450" matches
  "2,450 dollars"). For each reference word, the mark after it (`.` `,` `?` `!`, or `;` `:` as
  "other") is compared with the mark after the aligned hypothesis word. Abbreviation periods
  ("Dr.", "e.g.", "p.m.") are not marks.
- Precision and recall are per mark and over all marks (micro average).
- Each differing boundary gets a type: **missing comma**, **extra comma**, **false break** (the
  hypothesis ends a sentence where the reference does not), **run-on** (the reference ends a
  sentence where the hypothesis does not, including a missing final period), **question** (a `?`
  on one side only), **other**. A **lowercase start** (reference starts a sentence with a capital,
  hypothesis does not) is listed but not scored.
- A boundary is **at a seam** when pass 2 cut the audio there (between two pass-2 segments).
  `zclack-spike run` now records each utterance's pass-2 segments for this.
- Three stages: **B (pass 2)**, pipeline B's text as joined from its segments; **rules**, the
  rules applied the way the app does (each segment in order, then one rules pass over the joined
  text, trimmed, trailing `,`/`;` dropped); **rules + AI**, the same with the guarded Apple
  Intelligence step on each segment (prompt v3, app budget), the earlier cleaned text as context.

### Two inputs

1. **Fixtures as recorded** (`docs/spike/results/B__dictation.json`): the owner's 25 read
   prompts. Every one came back as a single pass-2 segment (no pause of 0.5 s or more), so this
   set has no seams.
2. **Fixtures with a pause** (`B__dictation__pause.json`, `zclack-spike run --pipeline B --pause
   0.8`): the same recordings with 0.8 s of silence inserted at the quietest 80 ms of the middle
   third of the speech, as at a thinking pause mid-sentence. Silero then cuts most utterances in
   two: 39 segments, 14 seams inside the reference. Synthetic: in a few clips the quietest point
   was inside a word, which damaged a word (d05 "expre / Check", d16 "store, passwords", d23 "72 /
   Two degrees"). Those errors are artifacts, not pass-2 behavior.

## Results (before any fix)

### Fixtures as recorded (no seams)

| Stage | P / R / F1 (all marks) | `.` P / R | `,` P / R | `?` P / R | `!` P / R | Errors (scored) | At seams |
|---|---|---|---|---|---|---|---|
| B (pass 2) | 98% / 92% / 95% | 97% / 100% | 100% / 81% | 100% / 100% | – | 5 | 0 |
| rules | 98% / 92% / 95% | 97% / 100% | 100% / 81% | 100% / 100% | – | 5 | 0 |
| rules + AI | 98% / 92% / 95% | 97% / 100% | 100% / 81% | 100% / 100% | – | 5 | 0 |

| Error type | B (pass 2) | rules | rules + AI |
|---|---|---|---|
| missing comma | 4 | 4 | 4 |
| extra comma | 0 | 0 | 0 |
| false break | 1 | 1 | 1 |
| run-on | 0 | 0 | 0 |
| question | 0 | 0 | 0 |
| other | 0 | 0 | 0 |
| lowercase start | 1 | 0 | 0 |

### Fixtures with a 0.8 s pause (14 seams)

| Stage | P / R / F1 (all marks) | `.` P / R | `,` P / R | `?` P / R | `!` P / R | Errors (scored) | At seams |
|---|---|---|---|---|---|---|---|
| B (pass 2) | 75% / 73% / 74% | 72% / 84% | 79% / 58% | 100% / 100% | – | 22 | 9 |
| rules | 75% / 73% / 74% | 72% / 84% | 79% / 58% | 100% / 100% | – | 22 | 9 |
| rules + AI | 77% / 73% / 75% | 72% / 84% | 83% / 58% | 100% / 100% | – | 21 | 9 |

| Error type | B (pass 2) | rules | rules + AI |
|---|---|---|---|
| missing comma | 4 (1 at seams) | 4 (1 at seams) | 4 (1 at seams) |
| extra comma | 3 | 3 | 2 |
| false break | 10 (8 at seams) | 10 (8 at seams) | 10 (8 at seams) |
| run-on | 5 | 5 | 5 |
| question | 0 | 0 | 0 |
| other | 0 | 0 | 0 |
| lowercase start | 3 | 1 | 0 |

## Error types, with examples

Reference on the left, final text (rules + AI) on the right; `‸` marks the boundary.

1. **Wrong sentence break at a pause (seam).** The largest error: 8 of the 10 false breaks in the
   pause run, and the one that grows with longer, more natural dictation. Parakeet transcribes
   each segment on its own, so it ends the first one with a period and starts the second with a
   capital. In 7 of the 8 the second segment starts with "And", "But" or "So":

   | id | Reference | Final text |
   |---|---|---|
   | d08 | ID is missing, ‸ but it should | ID is missing. ‸ But it should |
   | d09 | on December 18th, ‸ so I can | on december eighteenth. ‸ So I can |
   | d10 | including tax ‸ and a 15 | including tax. ‸ And a fifteen |
   | d13 | the design review, ‸ and Oluwaseun will | the design review. ‸ And Oluwasuan will |
   | d14 | last summer, ‸ and Tallinn was | last summer. ‸ And Tallinn was |
   | d17 | closed on Monday, ‸ and the parking | closed on Monday. ‸ And the parking |
   | d19 | color at first, ‸ but now I | color at first. ‸ But now I |

   The eighth (d23) is a splice artifact. Neither the rules nor the AI step can fix this today:
   each segment is cleaned on its own, the AI sees earlier text only as context it must not
   change, and the period belongs to the earlier segment.

2. **Missing comma before "and".** Parakeet often leaves out the serial (Oxford) comma and the
   comma between two clauses joined by "and". The references use both.

   | id | Reference | Final text |
   |---|---|---|
   | d12 | of blue pens, ‸ and one large | of blue pens ‸ and one large |
   | d14 (recorded) | Reykjavik, Copenhagen, ‸ and Tallinn | Rejjavik, Copenhagen ‸ and Tallinn |
   | d13 (recorded) | the design review, ‸ and Oluwaseun will | the design review ‸ and Oluwasuen will |
   | d17 (recorded) | closed on Monday, ‸ and the parking | closed on Monday ‸ and the parking |

3. **Greeting split into a sentence.** d01 "Hi Sam, ‸ thanks for sending" comes out as "Hi Sam. ‸
   Thanks for sending", inside one segment (no seam).

4. **No final period.** When a dictation ends with a short segment after a pause, Parakeet
   sometimes leaves off the final period: d05 "the wrong timestamps ‸", d07 "the tests pass ‸",
   d10 "the catering staff ‸", d20 "the shopping list ‸" (4 of the 5 run-ons in the pause run).

5. **Over-punctuation.** Rare: 3 extra commas in the pause run, two of them in d07 ("push With
   force, with lease, once") and one a splice artifact (d16). None in the recorded fixtures.

6. **Question marks.** No errors: both questions (d02, d25) keep their `?` in every stage, and no
   statement gets one.

7. **Capitals at seams (not scored).** A segment that continues a sentence keeps Parakeet's
   capital: "then push ‸ With force", "spinach, ‸ Two avocados". The rules never lowercase.

What pass 3 changes today: the rules fix lowercase sentence starts ("never store" → "Never
store"). The AI step's accepted output equals the rules output on every recorded fixture; in the
pause run it removed one extra comma. It adds no missing commas and cannot fix seams.
