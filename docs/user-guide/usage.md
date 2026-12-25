# Using zclack

zclack lives in the menu bar. It has no Dock icon. If it is not on your Mac yet, start with [Install, update and uninstall](install.md). What zclack keeps, and what it never does, is in [PRIVACY.md](../../PRIVACY.md).

- [First run](#first-run)
- [Dictating](#dictating)
- [When pasting doesn't work](#when-pasting-doesnt-work)
- [The menu](#the-menu)
- [Settings](#settings)

## First run

A window titled **Set Up zclack** walks through four steps. Steps already done are passed over.

1. **Let zclack hear you.** Click **Allow Microphone**. If access was refused before, the button is **Open System Settings**.
2. **Get Apple's speech model.** Click **Download**. macOS downloads it from Apple, once. **Try Again** appears if it fails.
3. **Let zclack paste for you.** Click **Open System Settings**. If macOS shows a message first, click **Open System Settings** there too. The rest depends on your macOS:
   - **macOS 27.3 or later:** under Privacy & Security → **System & App Protection Override**, click **+**, then **Choose App…**, and pick zclack in your Applications folder. Pick **Choose Apps**, add the apps you dictate into, and set each one to **Always**. Apps start with **Ask First**: macOS then drops what zclack pastes until you agree, once a day. Setup says when it worked; click **Continue**. A permission from before the update to 27.3 stays, for all apps. To limit it to chosen apps, click ⓘ next to zclack and turn off **Control Your Entire Mac and All Apps**. macOS then takes zclack off the list, so add it again as described here. To go back to all apps, remove zclack with **−**, add it again, and pick **Override System Protections**. macOS then lists five things that an app with this right could do. **Allow System & App Protection Override** works only after you click **OK** next to all five: they are one permission, so you can't leave any out. [PRIVACY.md](../../PRIVACY.md#permissions) says what zclack uses it for.
   - **Before macOS 27.3:** turn on **zclack** under Privacy & Security → **Device Control and Data Access** (**Accessibility** before macOS 27). If zclack is not listed, click **+** below the list and choose it in your Applications folder. Setup then continues by itself.

   The setup window stays in view at the right edge of the screen. If it doesn't notice the change, click **Restart zclack** (grayed out during a dictation); setup then continues where it was. **Skip, I'll Press ⌘V** leaves this off: zclack then copies your words and you paste them yourself.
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
- **Finishing**, then **Pasted**. "Pasted" means that something took the text from the clipboard, nearly always the app you are in. macOS does not say which program it was.
- **Didn't catch that** when there were no words.
- **Copied. Press ⌘V to paste.** when zclack could not paste.
- **macOS doesn't let zclack paste into …** when you have not allowed that app (macOS 27.3 or later). The text is copied: press ⌘V. With **Allow…**, macOS asks you about the app.
- **Nothing took the text.** when no app read it after zclack sent ⌘V, for example because the cursor was not in a text field. The text is on the clipboard: click where it should go and press ⌘V. Within about a minute, the panel then says "Pasted"; later, click **Dismiss**.
- **What you had copied is gone** or **Only part of what you had copied comes back**, after "Pasted", when zclack could not put your earlier clipboard back. Copy it again if you need it.
- **Not pasted: a password field is active.** with **Copy** and **Dismiss**.
- **Basic accuracy** while the better speech model is still loading (about 20 seconds at the first launch) or is unavailable.

If you change microphones in the middle of a dictation (AirPods connected or removed, a new default input), zclack carries on with the new one. If it can't, the dictation ends, the text heard so far is pasted or copied, and the panel says why.

If speech recognition fails while you speak, nothing is inserted. The panel gives the reason, says that your text was not pasted, and keeps the words heard so far, with **Copy** and **Dismiss**. If it fails after you stop, your words are pasted or copied as usual, and the panel adds that the end may be missing. It says the same if zclack had fallen too far behind to hear everything when you stopped. If no words were heard, there is only a message.

Text that was neither pasted nor copied stays until you click **Copy** or **Dismiss**, and so does text that nothing took. If you dictate again first, the panel shows it again afterwards, together with any new text that could not be pasted.

## When pasting doesn't work

Your words are not lost. They are on the clipboard or in the panel, and **Copy Last Dictation** in the menu usually copies them again.

- **"Copied. Press ⌘V to paste." every time:** the permission is off. Go to Settings → General and click **Allow…** next to "Paste into apps". If the panel asks you to release the hotkey sooner, let go of its keys when you stop speaking.
- **"macOS doesn't let zclack paste into …" (macOS 27.3 or later):** in System Settings → Privacy & Security → **System & App Protection Override**, click ⓘ next to zclack. Add the app there with **+**, and set it to **Always**. The **+** below the first list is for apps that control others, such as zclack itself. **Allow…** in the panel is a shorter way, if macOS shows its question. **Allow Until Tomorrow** there lasts a day.
- **"Nothing took the text" in an app where it should work:**
  - Click into the text field first. Some apps and fields don't accept pasting; try ⌘V there yourself.
  - macOS 27.3 or later: the app may be set to **Ask First**, and macOS is waiting for you to agree. Change it to **Always**.
  - Before macOS 27.3: turn zclack off and on again under **Device Control and Data Access** (**Accessibility** before macOS 27). If that doesn't help, remove it with **−** and add it with **+**.
- **"Pasted", but the text isn't there:** another program, such as a clipboard manager, probably read the text. Click where it should go, choose **Copy Last Dictation** and press ⌘V. In the clipboard manager, turn on ignoring temporary or automatic contents, if it has that setting.

## The menu

- The first line is the state, for example **Ready**, **Ready (copies only)** or **Listening**.
- When something needs you, one more item appears under it: **Finish Setup…**, **Choose Another Hotkey…** or **Fix Hotkey Conflict…**. ⌃⌥Space is also macOS's "Select next source in Input menu" shortcut; if that is on, this item leads to the instructions.
- **Start Dictation** (with the hotkey in its name) or **Stop Dictation**.
- **Copy Last Dictation** copies the last text again. zclack keeps it in memory only, until a later dictation has words or until you quit. It is grayed out for text that a password field blocked. Text that was not pasted can also be in the draft, if that is on.
- **History…**, while history is on or saved history exists. It lists dictations newest first, with search, **Copy** and **Delete** (and play and **Delete Audio** for entries with audio). An entry with audio says until when the recording is kept, and **Keep Recording** keeps it for good.
- **Settings…** (⌘,), **About zclack** with the version and build number, and **Quit zclack** (⌘Q). zclack asks before it quits during a dictation or with unpasted text in the panel, because that text would be lost. With the draft on, the alert says instead that zclack offers the text again the next time it opens. **About zclack** opens Settings → About.

The menu-bar icon is a waveform. It changes while you dictate, and shows a warning mark when setup is needed or the hotkey does not work.

From macOS 27.3 on, macOS has its own list in the menu bar. It shows which apps controlled other apps, and when. After a paste, zclack is in it, for example with "Accessed TextEdit". That means that zclack sent ⌘V to TextEdit; zclack does not see what is in there. macOS always shows this list.

## Settings

- **General:** the dictation hotkey, **Hold to Talk** or **Press to Toggle**, **Open at Login** (only for the copy in your Applications folder), the two permissions with an **Allow…** button when one is off (**Change…** when zclack may paste only into the apps you chose), and **Run Setup Again…**. To change the hotkey, click it and press the new shortcut. It needs ⌃, ⌥ or ⌘ (or is a function key on its own), and ⌘ alone with V, C, X, Z, A, Q or W is refused. Esc cancels, and **Reset to ⌃⌥Space** restores the default. If another app already uses the shortcut, zclack keeps the old one and says so. ⌥ with a character key works, but Settings warns that you can no longer type that character (⌥E starts accents on a US keyboard).
- **Dictation:** **Clean Up Text** and **AI Cleanup (Apple Intelligence)**, both on by default, **Join Dictations in a Row (Trial)**, off by default, and **Recognition**: **Parakeet (best accuracy)**, the default, or **Apple only (fastest)**, with no refinement and no AI cleanup. After you release the hotkey, zclack waits at most 0.8 s for AI cleanup still running; anything later keeps the rules' text. With **Join Dictations in a Row** on, when you dictate again in the same app without typing or clicking in between, zclack adds the missing space, and no capital in the middle of a sentence (ADR-019 in [DECISIONS.md](../../DECISIONS.md)).
  Under **Advanced**, **Models** lists each model's copies and the one in use. **Import Model…** takes a model folder (for example `~/Library/Application Support/zclack-spike/Models/parakeet-tdt-0.6b-v3`), copies it into zclack's own storage and checks every file against the fingerprints shipped in the app (ADR-016 in [DECISIONS.md](../../DECISIONS.md)). Only the models zclack ships can be imported. **Use** switches between copies and **Remove** deletes an imported one.
- **Privacy:** **Save history** and **Also save audio**, both off by default, **Delete recordings after 30 days**, on by default (only the audio is deleted, never the text; turning it off keeps every recording already saved, and turning it on again counts only for new ones; at most 10 minutes of a dictation's audio are saved), **Show History…** and **Delete All History…**. Turning history off asks whether to keep or delete what was saved. **Keep a draft while you speak**, off by default, saves your words on this Mac while you dictate, so that a crash does not lose them; after a crash or a quit, the panel offers them with **Copy** and **Dismiss** ([Privacy](../../PRIVACY.md#a-draft-while-you-speak-off-by-default)).
- **About:** version and build number, how old the source code of your copy is, **Privacy…**, **Acknowledgements…**, **Diagnostics…** and **What's New…**, which opens the changelog on GitHub in your browser.
  If something fails, open **Diagnostics…** and read the text: your versions and Mac, permissions, engine states, a few settings and recent failures, without any dictated text. **Copy** it and paste it into your problem report. zclack sends nothing ([what it logs](../../PRIVACY.md#what-zclack-logs)).
