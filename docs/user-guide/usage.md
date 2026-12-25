# Using zclack

zclack lives in the menu bar. It has no Dock icon. If it is not on your Mac yet, start with [Install, update and uninstall](install.md). What zclack keeps, and what it never does, is in [PRIVACY.md](../../PRIVACY.md).

- [First run](#first-run)
- [Dictating](#dictating)
- [The menu](#the-menu)
- [Settings](#settings)

## First run

A window titled **Set Up zclack** walks through four steps. Steps already done are passed over.

1. **Let zclack hear you.** Click **Allow Microphone**. If access was refused before, the button is **Open System Settings**.
2. **Get Apple's speech model.** Click **Download**. macOS downloads it from Apple, once. **Try Again** appears if it fails.
3. **Let zclack paste for you.** Click **Open System Settings** and turn on **zclack** under Privacy & Security → **Device Control and Data Access** (**Accessibility** on older macOS). If macOS shows a message first, click **Open System Settings** there too. If zclack is not listed, click **+** below the list and choose it in your Applications folder. The setup window stays in view at the right edge of the screen and continues by itself once zclack is on. If it doesn't, click **Restart zclack** (grayed out during a dictation); setup then continues where it was. **Skip, I'll Press ⌘V** leaves this off: zclack then copies your words and you paste them yourself.
4. **Try it.** Dictate into the text field. **Open at Login** is here, off by default. Click **Done**.

Setup opens at each launch until you click **Done** once. After that it opens only when the microphone or the speech model is missing.

## Dictating

Hold the hotkey (⌃⌥Space unless you change it), speak, and let go. The text is pasted into the app you were typing in.

A small panel at the bottom of the screen shows what is happening:

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="../assets/screens/panel-listening-dark.png">
    <img src="../assets/screens/panel-listening-light.png" alt="The panel before the first words: a level meter, “Listening” and a stop button." width="153">
  </picture><br>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="../assets/screens/panel-speaking-dark.png">
    <img src="../assets/screens/panel-speaking-light.png" alt="The panel with text: confirmed words, then gray words that may still change. Below them are the level meter, “Release to paste” and a stop button." width="528">
  </picture><br>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="../assets/screens/panel-pasted-dark.png">
    <img src="../assets/screens/panel-pasted-light.png" alt="The panel after letting go: a green check mark and “Pasted”." width="100">
  </picture>
</p>

- **Listening**, then your words as they arrive. Gray words may still change. **Stop** is always there.
- **Finishing**, then **Pasted**. "Pasted" means zclack sent ⌘V; macOS does not say whether the app accepted it.
- **Didn't catch that** when there were no words.
- **Copied. Press ⌘V to paste.** when zclack could not paste.
- **Not pasted: a password field is active.** with **Copy** and **Dismiss**.
- **Basic accuracy** while the better speech model is still loading (about 20 seconds at the first launch) or is unavailable.

If you change microphones in the middle of a dictation (AirPods connected or removed, a new default input), zclack carries on with the new one. If it can't, the dictation ends, the text heard so far is pasted or copied, and the panel says why.

If speech recognition fails while you speak, nothing is inserted. The panel gives the reason, says that your text was not pasted, and keeps the words heard so far, with **Copy** and **Dismiss**. If it fails after you stop, your words are pasted or copied as usual, and the panel adds that the end may be missing. It says the same if zclack had fallen too far behind to hear everything when you stopped. If no words were heard, there is only a message.

Text that was neither pasted nor copied stays until you click **Copy** or **Dismiss**. If you dictate again first, the panel shows it again afterwards, together with any new text that could not be pasted.

## The menu

- The first line is the state, for example **Ready**, **Ready (copies only)** or **Listening**.
- When something needs you, one more item appears under it: **Finish Setup…**, **Choose Another Hotkey…** or **Fix Hotkey Conflict…**. ⌃⌥Space is also macOS's "Select next source in Input menu" shortcut; if that is on, this item leads to the instructions.
- **Start Dictation** (with the hotkey in its name) or **Stop Dictation**.
- **Copy Last Dictation** copies the last text again. zclack keeps it in memory only, until a later dictation has words or until you quit. It is grayed out for text that a password field blocked. Text that was not pasted can also be in the draft, if that is on.
- **History…**, while history is on or saved history exists. It lists dictations newest first, with search, **Copy** and **Delete** (and play and **Delete Audio** for entries with audio). An entry with audio says until when the recording is kept, and **Keep Recording** keeps it for good.
- **Settings…** (⌘,), **About zclack** with the version and build number, and **Quit zclack** (⌘Q). zclack asks before it quits during a dictation or with unpasted text in the panel, because that text would be lost. With the draft on, the alert says instead that zclack offers the text again the next time it opens. **About zclack** opens Settings → About.

The menu-bar icon is a waveform. It changes while you dictate, and shows a warning mark when setup is needed or the hotkey does not work.

## Settings

- **General:** the dictation hotkey, **Hold to Talk** or **Press to Toggle**, **Open at Login** (only for the copy in your Applications folder), the two permissions with an **Allow…** button when one is off, and **Run Setup Again…**. To change the hotkey, click it and press the new shortcut. It needs ⌃, ⌥ or ⌘ (or is a function key on its own), and ⌘ alone with V, C, X, Z, A, Q or W is refused. Esc cancels, and **Reset to ⌃⌥Space** restores the default. If another app already uses the shortcut, zclack keeps the old one and says so. ⌥ with a character key works, but Settings warns that you can no longer type that character (⌥E starts accents on a US keyboard).
- **Dictation:** **Clean Up Text** and **AI Cleanup (Apple Intelligence)**, both on by default, **Join Dictations in a Row (Trial)**, off by default, and **Recognition**: **Parakeet (best accuracy)**, the default, or **Apple only (fastest)**, with no refinement and no AI cleanup. After you release the hotkey, zclack waits at most 0.8 s for AI cleanup still running; anything later keeps the rules' text. With **Join Dictations in a Row** on, when you dictate again in the same app without typing or clicking in between, zclack adds the missing space, and no capital in the middle of a sentence (ADR-019 in [DECISIONS.md](../../DECISIONS.md)).
  Under **Advanced**, **Models** lists each model's copies and the one in use. **Import Model…** takes a model folder (for example `~/Library/Application Support/zclack-spike/Models/parakeet-tdt-0.6b-v3`), copies it into zclack's own storage and checks every file against the fingerprints shipped in the app (ADR-016 in [DECISIONS.md](../../DECISIONS.md)). Only the models zclack ships can be imported. **Use** switches between copies and **Remove** deletes an imported one.
- **Privacy:** **Save history** and **Also save audio**, both off by default, **Delete recordings after 30 days**, on by default (only the audio is deleted, never the text; turning it off keeps every recording already saved, and turning it on again counts only for new ones; at most 10 minutes of a dictation's audio are saved), **Show History…** and **Delete All History…**. Turning history off asks whether to keep or delete what was saved. **Keep a draft while you speak**, off by default, saves your words on this Mac while you dictate, so that a crash does not lose them; after a crash or a quit, the panel offers them with **Copy** and **Dismiss** ([Privacy](../../PRIVACY.md#a-draft-while-you-speak-off-by-default)).
- **About:** version and build number, **Privacy…**, **Acknowledgements…** and **Diagnostics…**.
  If something fails, open **Diagnostics…** and read the text: your versions and Mac, permissions, engine states, a few settings and recent failures, without any dictated text. **Copy** it and paste it into your problem report. zclack sends nothing ([what it logs](../../PRIVACY.md#what-zclack-logs)).
