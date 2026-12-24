# Rules-only cleanup re-run: spoken numbers as digits

> **Record.** Measurement of 2026-12-01 behind [ADR-011](../../../DECISIONS.md#adr-011-spoken-numbers-as-digits).

- **Date:** 2026-12-01
- **Commit:** 6beba54 on `claude/charming-darwin-b27419` (ADR-011)
- **Command:** `xcrun swift run --package-path Tools/spike zclack-spike cleanup --rules-only`
- **Samples:** 41 (25 owner transcripts, 10 rambling, 6 adversarial); rules only, no model.

## Number formatting

Three samples changed because of ADR-011:

- **d09:** "six forty five PM on december eighteenth" → "6:45 p.m. on December 18". "around eight" stays (one to nine stay words; no minutes, AM/PM or o'clock).
- **d02:** "at three thirty?" → "at 3:30?". "one on one" stays.
- **d24:** "about ten minutes" → "about 10 minutes".

d12 ("three boxes … two packs … one large whiteboard eraser") and d25 ("the one that") stay as words, as designed. Samples whose numbers were already digits (d03, d10, d23, r14, …) are unchanged.

## Every sample with a number (id, input, rules output)

| id | input | rules |
|---|---|---|
| d02 | Can we move our one on one to Thursday at three thirty? Something came up on Wednesday. | Can we move our one on one to Thursday at 3:30? Something came up on Wednesday. |
| d03 | The quarterly numbers looked good overall, but revenue in the northeast region dropped by about 12%. | The quarterly numbers looked good overall, but revenue in the northeast region dropped by about 12%. |
| d08 | The API returns a 404 when the user ID is missing, but it should return a 400 with a clear error message. | The API returns a 404 when the user ID is missing, but it should return a 400 with a clear error message. |
| d09 | My flight lands at six forty five PM on december eighteenth, so I can meet you at the hotel around eight. | My flight lands at 6:45 p.m. on December 18, so I can meet you at the hotel around eight. |
| d10 | The total comes to $2,450, including tax and a 15% tip for the catering staff. | The total comes to $2,450, including tax and a 15% tip for the catering staff. |
| d11 | Call doctor Patel's office at Extension 4417 and ask whether the appointment can move to next Tuesday. | Call doctor Patel's office at Extension 4417 and ask whether the appointment can move to next Tuesday. |
| d12 | Order three boxes of printer paper, two packs of blue pens and one large whiteboard eraser. | Order three boxes of printer paper, two packs of blue pens and one large whiteboard eraser. |
| d19 | Honestly, I wasn't sure about the color at first, but now I really like how the living room turned out. | Honestly, I wasn't sure about the color at first, but now I really like how the living room turned out. |
| d20 | Add milk, eggs, spinach, two avocados, and a loaf of sourdough to the shopping list. | Add milk, eggs, spinach, two avocados, and a loaf of sourdough to the shopping list. |
| d22 | The meeting notes are in the shared folder under planning, then 2027, then Q1 Roadmap. | The meeting notes are in the shared folder under planning, then 2027, then Q1 Roadmap. |
| d23 | Set the thermostat to 68 degrees at night and 72 degrees during the day while we're away. | Set the thermostat to 68 degrees at night and 72 degrees during the day while we're away. |
| d24 | I'm running about ten minutes late because of traffic on the bridge. Start without me. | I'm running about 10 minutes late because of traffic on the bridge. Start without me. |
| d25 | Could you review my pull request when you get a moment? It's the one that adds offline model loading. | Could you review my pull request when you get a moment? It's the one that adds offline model loading. |
| r03 | Can you, can you send me the, um, the slides from the 3 o'clock meeting when you get a chance? | Can you, can you send me the the slides from the 3 o'clock meeting when you get a chance? |
| r04 | I don't, I don't really want to change the API right now, you know, because the release is on the 15th. | I don't, I don't really want to change the API right now because the release is on the 15th. |
| r07 | The the main issue is that we never tested it on macOS 26, so we we don't know if it works. | The the main issue is that we never tested it on macOS 26, so we we don't know if it works. |
| r09 | Uh, remind me to call Mom at 6 and also, um, to pick up the dry cleaning. | Remind me to call Mom at 6 and also to pick up the dry cleaning. |
| r14 | Okay so, um, the offsite is on March 12th in Denver and, uh, we have about 40 people coming. Priya is handling the hotel, she booked 25 rooms at the Hyatt, and Marcus is, he's doing the catering. The budget is $18,000 but we're already at, like, 16,500, so we we need to be careful. I don't think we can add the boat tour. Jen asked if we could do it on the 13th instead but the venue isn't free that day. So basically we're going with the original plan. Let me know by Friday if anything changes. | The offsite is on March 12th in Denver and we have about 40 people coming. Priya is handling the hotel, she booked 25 rooms at the Hyatt, and Marcus is, he's doing the catering. The budget is $18,000 but we're already at, like, 16,500, so we we need to be careful. I don't think we can add the boat tour. Jen asked if we could do it on the 13th instead but the venue isn't free that day. We're going with the original plan. Let me know by Friday if anything changes. |
| r16 | Hi Jordan, new paragraph, thanks for sending the budget numbers, um, they look right to me. New paragraph. I'll, I'll review the Q3 forecast by Tuesday and send you my notes. New paragraph. Best, Alex | Hi Jordan⏎⏎Thanks for sending the budget numbers they look right to me.⏎⏎I'll, I'll review the Q3 forecast by Tuesday and send you my notes.⏎⏎Best, Alex |

## Other differences from `docs/records/evaluations/2026-12-01-text-cleanup.md`

Seven rows (r01, r03, r05, r06, r09, r14, r16) lost a comma after a removed filler ("the, the slides" → "the the slides", "budget numbers, they" → "budget numbers they"). That comes from commit f5d1d12 ("keep a comma only in lists when removing fillers"), already on `main` before this work, not from number formatting: the normalizer never removes a comma.
