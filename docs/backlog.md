# Backlog

Groomed 2026-12-25: twelve branches were merged (ADR-027 to ADR-033), and what they finished or left open is noted below. Item numbers never change or get reused, so gaps are normal.

Order: first what can lose or expose the user's words, then what makes daily dictation better, then upkeep. Distribution comes last, because zclack is for personal use for now.

**Unattended** means an agent can finish and test it without the owner. Everything still lands on a branch and is merged on the owner's word.

## Next

| # | Item | Size | Unattended |
|---|---|---|---|
| 17 | PoC: join back-to-back dictations | M | Built, off by default (ADR-019); the owner tries it |

- **17. PoC: join back-to-back dictations.** Asked for by the owner 2026-12-22. Two dictations in a row are pasted as `First one.Second one.`
    - **Idea:** remember how the last paste ended and which app it went to. If the same app is in front and nothing was typed or clicked since, the cursor is still there: put a space before the new text, and start it with a small letter when the earlier text did not end a sentence. In every other case paste as today.
    - **No new permission.** `CGEventSource.counterForEventType` gives the number of key presses and clicks, not which keys. It works in the sandboxed app without Input Monitoring (checked 2026-12-22). Nothing about what was typed is read or stored, and the ending is kept in memory only.
    - **Not possible:** reading the text around the cursor. App Sandbox blocks it even with the paste permission (-25204, `docs/spike/report.md`), and leaving the sandbox gives up macOS's block on network access (ADR-008). So after a manual edit zclack can't know what is there.
    - **Answered:** zclack's own ⌘V and the hotkey stay out of the count, because key releases are counted instead of presses (ADR-019). Starting or stopping from the menu or the panel is a click, so that dictation is pasted as before.
    - **To try:** turn on **Join Dictations in a Row (Trial)** in Settings → Dictation. The steps are in `docs/verification/open-checks.md`.
    - **Known risks:** another program can move the cursor or change the text without a key or click (autocomplete, a page that clears its field by itself). A space at the start of an empty field is the likely mistake. Sending a message with Return or a click is noticed.
    - **Success:** in a day of normal use the owner sees the joins as right, and no wrong space or small letter that has to be fixed by hand more than rarely. Otherwise remove the code and the switch, and record why in ADR-019.
    - **Shape:** off by default behind a switch in Settings → Dictation, the decision in one pure function with a table of tests. In `main` since 2026-12-23, before the trial, by the owner's decision: the branch lacked the later fixes.

## Later

- **28. Microphone edge cases.** Aggregate and Continuity microphones are still prepared ahead, and stopping during a microphone switch can briefly stall the interface. Needs the real devices to check.
- **10. Neural Engine memory and power.** Not measured in the spike. The owner runs `sudo powermetrics` during dictation; the results go next to the spike report.
- **11. More voices and rooms.** Measured with 38 LibriSpeech readers and with other people talking added to the recordings ([evaluation](records/evaluations/2026-12-24-voices-and-noise.md)). Still missing: real recordings of ten other people ([how to record one](verification/record-another-voice.md)), and real rooms, fans, keyboards and distant microphones. The owner's 25 recordings remain the only ones of real dictation.
- **34. Loud background talk.** With other people talking 5 to 10 dB below the speaker, zclack finds no pauses inside a dictation and writes some of their words ([evaluation](records/evaluations/2026-12-24-voices-and-noise.md)).

## Needs the owner

- **Hand checks:** `docs/verification/2026-12-22-ux-and-install.md` first (Open at Login is waiting for the next restart), then `docs/verification/open-checks.md`. They include item 1, spoken numbers and seams, which has not been tried in the app.
- **31. macOS 27.3.** The owner's Mac has had 27.3.1 since 2026-12-25. zclack pastes there, both with every app allowed and with only chosen apps. The second did not work at first, because of where zclack posted ⌘V (ADR-027). Not tried yet: **Allow…**, **Ask First** and the clipboard. Work through [the check list](verification/2026-12-25-macos-27-3.md).
- **32. macOS 26.** zclack says it runs on macOS 26, but has only been run on macOS 27. Run it there once, or raise the minimum.
- **33. Required checks on `main`.** Both checks now report on every pull request, so require them in the repository's ruleset ([ADR-031](../DECISIONS.md#adr-031-a-red-result-means-a-fault), [their names](development.md#on-github)).

## Only if the built app will be shared

The source code has been public since 2026-12-23. This is about giving others an app that is ready to run.

- **12. Developer ID signing and notarization.** Needs a paid Apple Developer account (owner decision). Replaces the local self-signed identity for anything shared. The steps are ready: `Tools/release.sh` prepares a release ([Release zclack](release.md), [ADR-032](../DECISIONS.md#adr-032-how-zclack-would-be-shared)). It has never run against Apple's service.
    - Before that, re-read the Apple pages that could not be fetched for `docs/legal/foundation-models-terms.md` (item 13).

## Done

| # | Item | Where |
|---|---|---|
| 2, 3 | Microphone changes during a dictation; clipped first words | ADR-012 |
| 4 | A remote on GitHub, 2026-12-23: private at first, public since the same day | `origin` |
| 5 | Settings window and configurable hotkey | ADR-014, ADR-018 |
| 6, 7 | Faster confirmation (measured, no change); restarts across a pause | ADR-013 |
| 8 | History | ADR-015 |
| 9 | Model import | ADR-016 |
| 13 | Apple Foundation Models terms | `docs/legal/foundation-models-terms.md` |
| 14, 15, 16 | Reviewer follow-ups, split on 2026-12-22 | Items 18 and 20 to 28 |
| 18, 20, 19 | Text heard in a password field after a failure; unpasted text kept when a start or a restart would lose it | ADR-012, ADR-015, ADR-018 |
| 22 | A refused imported model is named in Settings → Dictation | ADR-016 |
| 23 | `run-all.sh` runs independent checks at the same time: 4:50 before, about 1:20 to 1:30 after | `Tools/ci/run-all.sh` |
| 24 | CloudKit check: containers written as `.init(for:)`, quotes in regex literals | `Tools/ci/check-privacy.sh` |
| 25 | Answers after a question and a line break are kept (after `?"` they already were); the restart cache forgets only the oldest | ADR-013 |
| 26 | Settings names the character an ⌥ hotkey takes from typing | ADR-014 |
| 29 | A phrase that only Apple heard is put back | ADR-026 |
| 21 | Failures are noted in macOS's log without any words, and Settings → About → Diagnostics… shows them | ADR-028 |
| 27 | Saved audio is limited: the first 10 minutes of a dictation, kept for 30 days unless you keep it | ADR-030 |
| 30 | A draft while you speak, off by default, so that a crash does not lose a dictation | ADR-029 |
