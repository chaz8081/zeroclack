# zclack backlog

Prioritized 2026-12-01, after dictation (ADR-009), text cleanup (ADR-010), spoken numbers (ADR-011) and the seam punctuation fix were merged into `main`.

How the order was set: problems that make daily dictation unreliable come first. Then usability, new features and measurement. Distribution comes last, because zclack is for personal use for now.

## P0: Check what just landed

1. **Try numbers and seam joins in the app.** Neither has been tried by hand yet.
   - Dictate "about ten minutes", "at three thirty", "on December eighteenth".
   - Dictate a sentence with a pause before "and" or "but".
   - Record the results in `docs/verification/`.

## P1: Daily reliability (small, high value)

2. ~~**Audio device changes mid-dictation.**~~ Done 2026-12-01 (ADR-012): capture restarts on the new input and the stream continues; if it can't, the dictation ends like a stop (text inserted) and the panel says why. Still to try by hand: AirPods in/out and a default-input switch mid-dictation.
3. ~~**Clipped first words.**~~ Done 2026-12-01 (ADR-012): audio lost at the start went from about 130 ms (170 ms on the first dictation) to about 60 ms, by preparing the engine ahead (microphone stays off; not for Bluetooth inputs until the owner checks AirPods, see ADR-012) and skipping TCC reads on the hotkey path.
4. **Housekeeping.**
   - Delete the merged branches and worktrees. As of 2026-12-22 (`git worktree list`, `git branch --merged main`): `cleanup/pass3` is gone; `claude/charming-darwin-b27419` and `claude/dazzling-leakey-40b27f` are merged into `main` but still exist, each with a worktree under `.claude/worktrees/`.
   - Decide on a private remote for backup. The repo has none. Pushing would publish the code to that host, so the owner decides where.

## P2: Usability

5. ~~**Settings window plus a configurable hotkey.**~~ Done 2026-12-02 (ADR-014): **Settings…** (⌘,) with General (hotkey recorder, hotkey mode), Cleanup (the menu's two toggles), Speech (Parakeet or Apple only) and Privacy tabs. History and audio retention settings come with item 8. ADR-018 reorganized the tabs into General, Dictation, Privacy and About; the steps below use the new places. Still to try by hand:
   - Open Settings from the menu while another app is in front: the window must come to the front. Close it and open it again.
   - Click the hotkey, press ⌃⌥D: the menu's **Start Dictation** item and the panel's stop hint ("⌃⌥D to finish", for a dictation started from the menu) show ⌃⌥D, and holding ⌃⌥D dictates. ⌃⌥Space no longer does.
   - Record the current shortcut again: no dictation starts while recording. Press Esc while recording, and switch to another app while recording: the old hotkey still works afterwards.
   - Try ⇧A, a bare letter, ⌘V or ⌘C: refused with a message. Try F13 alone and ⌘⇧V: accepted.
   - Start a dictation from the menu while recording: recording ends and the hotkey stops the dictation. Minimize the Settings window while recording: recording ends and the old hotkey works.
   - Switch the input source (e.g. to Dvorak) with a letter hotkey set: the menu shows the new name without reopening zclack.
   - Try a shortcut another app holds (if one is at hand): refused, and the old hotkey still works.
   - Enable a macOS shortcut (System Settings → Keyboard → Keyboard Shortcuts) and record it: the warning appears in Settings → General, and the menu offers **Fix Hotkey Conflict…**, which opens that tab.
   - Quit and relaunch: the new hotkey is kept. **Reset to ⌃⌥Space** restores the default.
   - Settings → Dictation → Recognition → **Apple only (fastest)**: the panel never says "Basic accuracy" and text is never refined; relaunch: Parakeet is not loaded. Back to **Parakeet (best accuracy)**: it loads and refines the next dictation once ready.
   - Settings → About: **Privacy…** and **Acknowledgements…** open their windows.
6. **Done (2026-12-02, ADR-013): faster confirmation.** Measured; no faster setting met the WER and false-break limits, so Silero's 0.5 s stays (now one constant, configurable through `EngineHub`). See `docs/cleanup/confirmation-latency.md`.
   Original item: **Faster confirmation.** Text turns from gray to confirmed about 0.77 s after a pause, because Silero's minimum silence is 0.5 s.
   - Tune it with `zclack-spike run` on the owner recordings, checking word error rate, confirm latency and false splits.
   - Keep the seam fix's gains: false sentence breaks went from 10 to 3.
7. **Done (2026-12-02, ADR-013): restarts across a pause.** A seam rule drops the earlier segment's last sentence when the next segment repeats it and goes on. See `docs/cleanup/2026-11-30-eval.md`, "Restarts across a pause".
   Original item: **Restarts across a pause.** A restart split by a pause of 0.5 s or more lands in two segments, so cleanup never removes it.
   - Let the model see, and edit, the end of the previous segment.
   - The guard rules and the cleanup evaluation (`zclack-spike cleanup`) must still pass.

## P3: Features

8. ~~**History (opt-in).**~~ Done 2026-12-02 (ADR-015): Settings → Privacy has **Save history** and **Also save audio** (both off) and **Delete All History…**; the menu's **History…** window lists, searches, copies, plays and deletes. SwiftData store in `Application Support/History.noindex` (CloudKit off, excluded from backup and Spotlight); PRIVACY.md describes exactly what is kept. Still to try by hand:
   - Fresh install (or history never turned on): no **History…** in the menu, and no `History.noindex` folder in `~/Library/Containers/dev.zclack.app/Data/Library/Application Support`.
   - Turn on **Save history**, dictate twice (once pasted, once with Accessibility off so it is copied): **History…** appears and lists both, newest first, with "pasted" and "copied". Search narrows the list. Copy puts the text on the clipboard.
   - `tmutil isexcluded <that folder>` prints `[Excluded]`; `mdfind -onlyin <that folder> <a dictated word>` finds nothing.
   - Turn on **Also save audio**, dictate: the entry has Play; it plays the dictation; **Delete Audio** removes Play and the `.wav` file in `Audio/`. The microphone indicator behaves exactly as with audio off.
   - Delete one entry: it and its `.wav` disappear at once. **Delete All…** (window or Settings): the folder is gone.
   - With entries saved, turn off **Save history**: the Keep/Delete question appears. Keep: entries stay, **History…** stays in the menu, new dictations are not saved, **Also save audio** is off. Turn it on and off again and choose Delete: the folder is gone and **History…** leaves the menu.
   - Quit and relaunch with history on: entries are still there.
9. ~~**Model import.**~~ Done 2026-12-02 (ADR-016): Settings → Dictation → Advanced → Models (Settings → Speech before ADR-018), **Import Model…** copies a chosen folder into the container's Application Support and checks it file by file against the manifest shipped in the app (`models.sha256` + `models.json`); unknown, missing or mismatched files are refused, nothing half-copied stays. Offers only the two approved models zclack ships (Parakeet TDT 0.6B v3, Silero VAD). **Adds the `com.apple.security.files.user-selected.read-only` entitlement (owner-approved 2026-12-02).** Still to try by hand:
   - Settings → Dictation → Advanced: the list shows Parakeet TDT 0.6B v3 and Silero VAD "Inside the app", both in use.
   - **Import Model…**, choose `~/Library/Application Support/zclack-spike/Models/parakeet-tdt-0.6b-v3`: progress shows, then "Imported Parakeet TDT 0.6B v3: all 23 files match…"; the imported row is in use; the note under **Recognition** says "Preparing…", then "Ready."; dictation is refined.
   - Quit and relaunch: the imported copy is still in use and Parakeet loads without a long pause (no re-hash).
   - Choose the parent `Models` folder: refused, "contains parakeet-tdt-0.6b-v3. Choose that folder." Choose any other folder: refused with the list of models.
   - Copy the model folder to the Desktop, append a byte to `config.json` (`printf x >> config.json`), import it: refused, "did not match the fingerprint… (config.json)". Add an extra file instead: refused, "… not part of Parakeet TDT 0.6B v3 (…). Remove the extra files and import again."
   - With the imported copy in use, edit a file inside `~/Library/Containers/dev.zclack.app/Data/Library/Application Support/Models/parakeet-tdt-0.6b-v3` and relaunch: the row says its files changed and zclack uses the copy inside the app.
   - **Use** on the bundled row switches back (Parakeet reloads); **Remove** on the imported row asks first, then deletes it.

17. **Continuity with the text around the cursor.** Asked by the owner 2026-12-22; not decided.
    - Reading that text needs the Accessibility API. App Sandbox blocks it even with the permission granted (-25204, `docs/spike/report.md`), and leaving the sandbox gives up the guarantee that macOS blocks all network access (ADR-008).
    - Possible inside the sandbox, with no new permission: remember how the last pasted dictation ended. If the same app is in front and nothing was typed or clicked since, the cursor is still there, so add a space and match the capital letter. Today two dictations in a row are pasted with no space between them. `CGEventSource.counterForEventType` gives the number of key presses and clicks, not which keys; checked 2026-12-22 in the sandboxed test app without Input Monitoring. zclack's own ⌘V has to be left out of the count. After a manual edit zclack would paste as it does today.

## P4: Measurement

10. **Neural Engine memory and power.** Not measured in the spike. Run `sudo powermetrics` during dictation (the owner runs it) and record the results next to the spike report.
11. **More voices and rooms.** All 25 test recordings are from one speaker. Add other speakers and noisy rooms before trusting the word error rate numbers more widely.

## P5: Distribution (only if zclack will be shared)

12. **Developer ID signing and notarization.** Needs a paid Apple Developer account (owner decision). Replaces the local self-signed identity for anything shared.
13. **Apple Foundation Models terms.** Review Apple's acceptable-use requirements for the on-device model before distributing (ADR-010). **Done 2026-12-01:** `docs/legal/foundation-models-terms.md`. No action needed for personal use; zclack's use (on-device rewrite of the user's own dictation, with guard) fits the acceptable-use requirements. Before distribution, re-read the Apple pages that could not be fetched (documentation, rest of the PLA).

## Reviewer follow-ups

Known gaps that reviews found and left. None blocks daily use.

14. **Checks and cleanup**
    - The CloudKit check misses `let c: ModelContainer = try .init(for:)`, and a regex literal containing a quote can confuse its string stripping.
    - An answer after a question ending in `?"` can still be dropped, the restart cache clears at 1,024 entries, and the evaluation text omits the 4-segment limit.
15. **Audio and hotkey**
    - Aggregate and Continuity microphones are still prepared ahead, and stopping during a microphone switch can briefly stall the UI.
    - No warning when ⌥ plus a character takes away a character the layout types.
    - Saved history audio has no length cap.
16. **Panel, setup and errors**
    - If microphone access is turned off while unpasted text is showing, the next dictation attempt clears that text before zclack notices.
    - After a speech recognition failure the text is offered for copying (and saved to history, if on) even if a password field had focus.
    - An imported model copy refused at launch is visible only when **Advanced** is expanded.
    - Raw errors are not logged anywhere.
