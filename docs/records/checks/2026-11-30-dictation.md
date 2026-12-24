# Owner end-to-end check: dictation core slice

> **Record.** Finished owner check of 2026-11-30, of [ADR-009](../../../DECISIONS.md#adr-009-dictation-core-slice). What is still open is in [open hand checks](../../verification/open-checks.md).

- **Date:** 2026-11-30
- **macOS:** 27.2.1 (Apple Silicon, M4 Max)
- **Commit:** 6400701 on `dictation/core-slice`
- **Build:** `Tools/ci/build-app.sh`, Release, signed with the owner's local self-signed identity ("zclack Local Signing")
- **Checklist:** plan Task 15 (`docs/records/plans/2026-11-30-dictation.md`)

| # | Check | Result | Notes |
|---|---|---|---|
| 1 | First launch setup | Pass, after fixes | The setup window appeared at launch. On macOS 27 the Accessibility list is called "Device Control and Data Access". `CGRequestPostEventAccess` did not add zclack to it, so Allow… now opens System Settings and shows Zclack.app in Finder for adding with + or dragging in (397f91b). macOS reports Accessibility changes to a running app only after it restarts; a Restart zclack button relaunches it and reopens setup with the new status (6400701). The setup window could be left on another Space after closing System Settings; it now follows the active Space and returns when a permission changes (ee5afa8). |
| 2 | Menu status / Parakeet active | Pass | The panel header showed "Listening · refined by Parakeet" (label added in 4c5b513). |
| 3 | TextEdit | Pass, after fixes | Pastes on release. One word stayed gray but was inserted; fixed so words pass 2 skipped show as final (e3661fd). |
| 4 | Safari, Notes, Slack, VS Code | Pass | Paste worked in all four. |
| 5 | Clipboard restore | Pass | The owner "thinks" it worked: the previous clipboard came back after dictating. |
| 6 | Toggle mode | Pass | One press starts, a second press inserts. |
| 7 | Secure input (Terminal Secure Keyboard Entry) | Pass | Nothing was pasted; the text stayed in the panel with Copy and Dismiss. |
| 8 | Without Accessibility | Pass | Long dictation: text was copied and pasted with ⌘V. |
| 9 | Offline (Wi-Fi off) | Pass | |
| 10 | Long dictation (30 s+) | Pass | Long dictation with Accessibility off was inserted in full. |
| extra | Stop control | Pass, after fix | Dictation started from the menu could only be stopped with the hotkey; the panel now has a Stop button that doesn't take focus (009e206). |

## Owner observations not yet addressed
- Pass 2 does not "clean up" rambling speech. That is by design: Parakeet corrects mis-heard words, and filler removal and punctuation cleanup belong to pass 3, which this slice leaves out (ADR-009).
- Removing zclack from Device Control and Data Access is not reflected until zclack restarts (macOS limitation; the setup text says so).
