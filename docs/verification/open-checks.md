# Open hand checks

What only the owner can check: real keys, microphones, windows and System Settings. Each part covers something already built and tested automatically. Moved here from `docs/backlog.md` on 2026-12-22; the numbers are the backlog's.

Do `2026-12-22-ux-and-install.md` first: it covers install, setup, the panel, the menu and Settings. When a part here is done, write the date and what you saw under it.

## Numbers and seams (item 1, ADR-011)

- Dictate "about ten minutes", "at three thirty", "on December eighteenth".
- Dictate a sentence with a pause before "and" or "but".

## Pauses (ADR-020)

- Say half a sentence, wait 2 to 4 seconds, finish it: one sentence, no word twice, no capital in the middle.
- Say a short sentence, wait about 3 seconds, then stop: the sentence is there once. Look at the panel during the wait too.
- Say a word, wait 1 to 3 seconds, say it again and go on ("send the… the report", "restart the server… server and check"): the word is there once, also with AI Cleanup off (ADR-021).
- Talk for about a minute with several pauses. Note any wrong sentence break and roughly where it was.

## Quitting and unpasted text (ADR-025)

- Start a dictation from the menu, say something, then menu → **Quit zclack**. An alert comes to the front. **Keep Dictating**: the app you were in has the keyboard again, and the stopped dictation is pasted there.
- The same again with **Quit**: zclack quits.
- Dictate into a password field, then into TextEdit: after "Pasted", the panel shows the first text again, with **Copy** and **Dismiss**.

## The draft (ADR-029)

Turn on **Keep a draft while you speak** in Settings → Privacy first. The file is named in [PRIVACY.md](../../PRIVACY.md#a-draft-while-you-speak-off-by-default).

- Dictate for a while, and during it click into a real password field (a website's, or `sudo` in Terminal with secure keyboard entry): the file is gone within a moment, and stays gone when you leave the field and speak on.
- Force quit zclack (Activity Monitor) in the middle of a long dictation and open it again: the panel offers the text with **Copy** and **Dismiss**, and pastes nothing by itself. All but the last seconds are there.
- After **Dismiss**, quit and reopen: nothing is offered.
- Quit from the menu during a dictation: the alert says the text is offered again, and it is.
- `tmutil isexcluded` on the `Draft.noindex` folder prints `[Excluded]`.

## Microphones (items 2 and 3, ADR-012)

- Connect and disconnect AirPods during a dictation, and change the default input during one. The dictation carries on, or ends with the text pasted and a reason in the panel.
- The numbered AirPods steps are in ADR-012 in `DECISIONS.md`.

## Settings and hotkey (item 5, ADR-014)

- Open Settings from the menu while another app is in front: the window must come to the front. Close it and open it again. Owner, 2026-12-23: with Ghostty in front it opened behind Ghostty's window. Fixed (`WindowFront`); check again with Ghostty, also with Settings already open behind it, and that typing works in it without a click.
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

## History (item 8, ADR-015)

- Fresh install (or history never turned on): no **History…** in the menu, and no `History.noindex` folder in `~/Library/Containers/dev.zclack.app/Data/Library/Application Support`.
- Turn on **Save history**, dictate twice (once pasted, once with Accessibility off so it is copied): **History…** appears and lists both, newest first, with "pasted" and "copied". Search narrows the list. Copy puts the text on the clipboard.
- `tmutil isexcluded <that folder>` prints `[Excluded]`; `mdfind -onlyin <that folder> <a dictated word>` finds nothing.
- Turn on **Also save audio**, dictate: the entry has Play; it plays the dictation; **Delete Audio** removes Play and the `.wav` file in `Audio/`. The microphone indicator behaves exactly as with audio off.
- Delete one entry: it and its `.wav` disappear at once. **Delete All…** (window or Settings): the folder is gone.
- With entries saved, turn off **Save history**: the Keep/Delete question appears. Keep: entries stay, **History…** stays in the menu, new dictations are not saved, **Also save audio** is off. Turn it on and off again and choose Delete: the folder is gone and **History…** leaves the menu.
- Quit and relaunch with history on: entries are still there.
- **Update from the version without recording limits** (ADR-030), with history and at least one recording saved: open **History…** after installing. Every entry is there, its text copies, its recording plays and says "Recording kept until you delete it". No `Upgrade` folder is left in `History.noindex`.
- With audio on, dictate: the entry says it is kept until a date 30 days ahead. **Keep Recording** changes that to "kept until you delete it", also after a relaunch.
- Turn off **Delete recordings after 30 days**: every recording in History changes to "kept until you delete it". Dictate: the new one has no date either. Turn it on again: earlier ones stay without a date, and the next dictation gets one.
- Dictate for more than 10 minutes with audio on: the whole text arrives, the recording is 10 minutes long, and the entry says it holds only the first 10 minutes.
- With a long history, type quickly in the History window's search field: typing does not stall, and "No Results" does not flash.

## Model import (item 9, ADR-016)

- Settings → Dictation → Advanced: the list shows Parakeet TDT 0.6B v3 and Silero VAD "Inside the app", both in use.
- **Import Model…**, choose `~/Library/Application Support/zclack-spike/Models/parakeet-tdt-0.6b-v3`: progress shows, then "Imported Parakeet TDT 0.6B v3: all 23 files match…"; the imported row is in use; the note under **Recognition** says "Preparing…", then "Ready."; dictation is refined.
- Quit and relaunch: the imported copy is still in use and Parakeet loads without a long pause (no re-hash).
- Choose the parent `Models` folder: refused, "contains parakeet-tdt-0.6b-v3. Choose that folder." Choose any other folder: refused with the list of models.
- Copy the model folder to the Desktop, append a byte to `config.json` (`printf x >> config.json`), import it: refused, "did not match the fingerprint… (config.json)". Add an extra file instead: refused, "… not part of Parakeet TDT 0.6B v3 (…). Remove the extra files and import again."
- With the imported copy in use, edit a file inside `~/Library/Containers/dev.zclack.app/Data/Library/Application Support/Models/parakeet-tdt-0.6b-v3` and relaunch: the row says its files changed and zclack uses the copy inside the app.
- **Use** on the bundled row switches back (Parakeet reloads); **Remove** on the imported row asks first, then deletes it.

## Joining dictations in a row (item 17, ADR-019)

Turn on Settings → Dictation → **Join Dictations in a Row (Trial)**, then use zclack normally for a day. First, in a text field:

- Dictate two sentences with the hotkey, one after the other, touching nothing in between: `First one. Second one.` If there is never a space, macOS counts something zclack did not expect; that ends the trial, or needs another look.
- Dictate, press Return, dictate: the second starts with no space.
- Dictate, click somewhere else in the text, dictate: no space is added.
- Dictate, switch to another app with ⌘Tab, dictate: no space is added.
- In a chat app: dictate, send with Return, dictate: the empty field gets no space.
- Repeat the first two with **Press to Toggle**.

During the day, note every space or small letter that was wrong, and in which app.
