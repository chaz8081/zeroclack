# zclack backlog

Groomed 2026-12-22, after the new interface and installer (ADR-017, ADR-018) went into `main`. Every open item was checked against the code that day. Item numbers never change or get reused, so gaps are normal.

Order: first what can lose or expose the user's words, then what makes daily dictation better, then upkeep. Distribution comes last, because zclack is for personal use for now.

**Unattended** means an agent can finish and test it without the owner. Everything still lands on a branch and is merged on the owner's word.

## Next

| # | Item | Size | Unattended |
|---|---|---|---|
| 18 | Text from a password field can reach history after a failure | S | Yes |
| 20 | Unpasted text is lost if microphone access was turned off | S | Yes |
| 19 | **Restart zclack** discards unpasted text | S | Yes |
| 17 | PoC: join back-to-back dictations | M | Build and tests; the owner tries it |
| 22 | A refused imported model is easy to miss | S | Yes |
| 23 | `task test` takes about 5 minutes | S | Yes |

- **18. Text from a password field can reach history after a failure.** On a normal stop, text blocked by a password field is not saved and **Copy Last Dictation** refuses it. If speech recognition fails instead, `AppModel.pipelineEnded` never looks at the password field: the text is saved to history (if on) and can be copied from the menu.
    - Done when: a failure while secure input is active is treated like a blocked paste (no history, no **Copy Last Dictation**, **Copy** and **Dismiss** in the panel), with tests. PRIVACY.md describes today's behavior (step 5 of "What zclack does while you dictate"), so it changes with the fix.
- **20. Unpasted text is lost if microphone access was turned off.** `startDictation` trusts the last known access to start faster (ADR-012), so the new dictation clears the kept text before zclack notices that access is gone.
    - Done when: the kept text is still in the panel afterwards, with the reason, and the hotkey path reads no permission status before the microphone starts.
- **19. Restart zclack discards unpasted text.** Text waiting in the panel with **Copy** and **Dismiss** is gone after the restart.
    - Done when: the button is off while such text is waiting and the setup step says why. Never write the text to disk to carry it over.
- **17. PoC: join back-to-back dictations.** Asked for by the owner 2026-12-22. Two dictations in a row are pasted as `First one.Second one.`
    - **Idea:** remember how the last paste ended and which app it went to. If the same app is in front and nothing was typed or clicked since, the cursor is still there: put a space before the new text, and start it with a small letter when the earlier text did not end a sentence. In every other case paste as today.
    - **No new permission.** `CGEventSource.counterForEventType` gives the number of key presses and clicks, not which keys. It works in the sandboxed app without Input Monitoring (checked 2026-12-22). Nothing about what was typed is read or stored, and the ending is kept in memory only.
    - **Not possible:** reading the text around the cursor. App Sandbox blocks it even with the paste permission (-25204, `docs/spike/report.md`), and leaving the sandbox gives up macOS's block on network access (ADR-008). So after a manual edit zclack can't know what is there.
    - **Questions to answer first:** whether zclack's own ⌘V and the hotkey (including its repeats while held) can be left out of the count reliably; what starting or stopping from the menu or the panel does to it.
    - **Known risks:** another program can move the cursor or change the text without a key or click (autocomplete, a chat app that clears the field after sending). A space at the start of an empty field is the likely mistake.
    - **Success:** in a day of normal use the owner sees the joins as right, and no wrong space or small letter that has to be fixed by hand more than rarely. Otherwise drop it and record why.
    - **Shape:** its own branch, off by default behind a switch in Settings → Dictation, the decision in one pure function with a table of tests. Merged only after the owner has tried it.
- **22. A refused imported model is easy to miss.** If an imported copy fails its check at launch, zclack uses the one inside the app and says so only under **Advanced**, which is closed by default.
    - Done when: Settings → Dictation says it without opening **Advanced**.
- **23. `task test` takes about 5 minutes.** 4:50 on 2026-12-22, one step after another; most steps don't depend on each other.
    - Done when: `run-all.sh` runs the independent parts at the same time, still runs every check, prints each part's output together, and fails if any part fails (tested with a planted failure).

## Later

- **24. Gaps in the CloudKit check.** `check-privacy.sh` misses `let c: ModelContainer = try .init(for:)`, and a regex literal containing a quote can confuse its string stripping. Size S, unattended.
- **25. Seam rule leftovers.** An answer after a question that ends in `?"` can still be dropped. The restart cache is emptied at 1,024 entries instead of dropping the oldest. The evaluation text leaves out the 4-segment limit. Size S, unattended.
- **26. ⌥ with a character key as the hotkey.** ⌥E takes the accent key from every app, and Settings accepts it without a warning (ADR-014). Size S, unattended.
- **28. Microphone edge cases.** Aggregate and Continuity microphones are still prepared ahead, and stopping during a microphone switch can briefly stall the interface. Needs the real devices to check.
- **10. Neural Engine memory and power.** Not measured in the spike. The owner runs `sudo powermetrics` during dictation; the results go next to the spike report.
- **11. More voices and rooms.** All 25 test recordings are from one speaker. Add other speakers and noisy rooms before trusting the word error rate more widely.

## Needs the owner

- **Hand checks:** `docs/verification/2026-12-22-ux-and-install.md` first (Open at Login is waiting for the next restart), then `docs/verification/open-checks.md`. They include item 1, spoken numbers and seams, which has not been tried in the app.
- **21. A local error log.** Raw errors are not recorded anywhere, so a failure can't be looked into later. Proposal: macOS's own log, on this Mac only, error types and codes, never dictated text. Needs a yes, because PRIVACY.md would have to say so.
- **27. A length cap for saved audio.** Audio saved with history has no limit. Decide the longest recording to keep.
- **4. Housekeeping.**
  - A private remote for backup: the repository has none, so this Mac holds the only copy. The owner decides where.
  - Two worktrees from other sessions, `charming-darwin-b27419` and `dazzling-leakey-40b27f`, are merged into `main` and have no changes. They can be deleted with their branches once the owner agrees, and so can the merged branch `polish/ux`.

## Only if zclack will be shared

- **12. Developer ID signing and notarization.** Needs a paid Apple Developer account (owner decision). Replaces the local self-signed identity for anything shared.
    - Before that, re-read the Apple pages that could not be fetched for `docs/legal/foundation-models-terms.md` (item 13).

## Done

| # | Item | Where |
|---|---|---|
| 2, 3 | Microphone changes during a dictation; clipped first words | ADR-012 |
| 5 | Settings window and configurable hotkey | ADR-014, ADR-018 |
| 6, 7 | Faster confirmation (measured, no change); restarts across a pause | ADR-013 |
| 8 | History | ADR-015 |
| 9 | Model import | ADR-016 |
| 13 | Apple Foundation Models terms | `docs/legal/foundation-models-terms.md` |
| 14, 15, 16 | Reviewer follow-ups, split on 2026-12-22 | Items 18 and 20 to 28 |
