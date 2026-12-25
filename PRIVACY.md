# Privacy

zclack turns your speech into text on your Mac. Privacy is the point of the app, not a setting.

**Current status (early development):** dictation works. Hold the hotkey (⌃⌥Space unless you change it in Settings), speak, and release to insert the text into the app you are using. This document is updated as each feature is built.

## What zclack promises

- **Your audio and text never leave your Mac.** Speech recognition and text cleanup run entirely on this computer.
- **zclack cannot connect to the internet.** It runs in Apple's App Sandbox without the network permission, so macOS blocks every network connection zclack itself makes. **What's New…** in Settings → About, and a web link you click in the Privacy or Acknowledgements window, only hand the address to your browser. The zclack app never downloads, uploads, or checks for updates: the model downloader lives only in the developer tools, and the app you run contains no download routine of zclack's own. Installing from the source code is different. `Tools/install.sh` asks before it downloads the speech models from huggingface.co, and building fetches the source of the libraries zclack uses from GitHub. One library zclack uses (FluidAudio) contains its own model downloader. zclack switches it off at launch, and the sandbox would block it anyway.
- **AI cleanup stays on your Mac.** When AI cleanup is on, zclack asks Apple Intelligence's on-device model to tidy each stretch of text. zclack never uses Apple's Private Cloud Compute, so the text isn't sent to Apple's servers, and the privacy check fails the build if any of zclack's code or the app itself references it. Turn it off in Settings → Dictation (**AI Cleanup (Apple Intelligence)**); **Clean Up Text**, on the same tab, turns off the rule-based tidy-up too.
- **zclack only hears the hotkey, not your typing.** The hotkey is registered with macOS, which tells zclack only when that key combination is pressed and released; zclack needs no Input Monitoring permission. The hotkey recorder in Settings reads the keys you press only while zclack's Settings window is in front and you are recording a shortcut. If you turn on **Join Dictations in a Row (Trial)** in Settings → Dictation (off by default), zclack also asks macOS how many keys and clicks there have been, to see whether the cursor is still where the last dictation ended. That is a number; macOS doesn't say which keys.
- **No tracking.** No analytics, telemetry, crash-reporting services, or advertising identifiers.
- **Models stay local.** The zclack app never fetches models. The Parakeet speech model and the Silero voice-activity model ship inside the app, and the project's privacy check confirms the bundled files match a published list of fingerprints (`Tools/models/models.sha256`).
- **Models you import are checked, and only read from the folder you choose.** Settings → Dictation → Advanced → **Import Model…** lets you pick a model folder. zclack can read that folder (only that folder, and only while it imports it: macOS grants this when you choose it, and zclack gives it back when the import ends), copies it into zclack's own storage on this Mac (`~/Library/Containers/dev.zclack.app/Data/Library/Application Support/Models`), and uses the copy only if every file matches the fingerprints shipped inside the app, the same list as `Tools/models/models.sha256`. A folder with an unknown, missing or different file is refused and nothing is kept. zclack can import only the models it already ships (Parakeet TDT 0.6B v3 and Silero VAD); nothing is downloaded, and zclack never changes or deletes the folder you chose. **Remove** in Settings deletes zclack's copy.
- **Apple's speech model is downloaded by macOS, and only if you agree.** zclack uses Apple's on-device speech recognizer. If macOS doesn't have the English model yet, zclack's setup window says so, and nothing is downloaded until you click **Download**. macOS (not zclack) then downloads it from Apple once and keeps it for zclack's use. After that, everything works offline.
- **History is off by default.** zclack keeps a history of your dictations only if you turn on **Save history** in Settings → Privacy, and their audio only if you also turn on **Also save audio**. A recording is deleted after 30 days unless you keep it or switch that deletion off. History stays on this Mac, is excluded from backups, never syncs, and you can delete one entry or everything at any time. See [History](#history-off-by-default) below.
- **A draft is off by default.** Only if you turn on **Keep a draft while you speak** in Settings → Privacy does zclack put the words being spoken, and text that was not pasted, in a file, so that a crash does not lose them. It removes a dictation's words once they are pasted or copied. See [A draft while you speak](#a-draft-while-you-speak-off-by-default) below.

## What zclack does while you dictate

1. Audio from your microphone is held in memory only while you are dictating. macOS shows its microphone indicator during that time. Between dictations zclack keeps its audio engine prepared so the next dictation starts sooner, but the microphone stays off: nothing is captured and macOS shows no indicator (checked with the built-in microphone). zclack does not prepare a Bluetooth microphone (such as AirPods) ahead of time, and stops preparing if you turn off its microphone access.
2. Apple's on-device recognizer shows live text in a small panel. The Parakeet model then refines each sentence. The panel's level meter uses one loudness number, taken from the audio zclack is already capturing. It is never stored.
3. If cleanup is on, zclack's rules tidy each refined sentence, and the whole text once more when you finish (filler words like "um", spacing, capitals, spoken "new line" and "new paragraph"). Then, if AI cleanup is on, Apple Intelligence on this Mac removes false starts and repeated words. Its result is used only if it keeps your numbers, names and negations, adds no word and changes little; otherwise the rules' text is used.
4. When you finish, the final text is placed on the clipboard, kept to this Mac (never shared to your other devices through Universal Clipboard), marked as temporary so clipboard managers that honor the marker skip it, and pasted into the app you are typing in. zclack hands the text over only when something reads it from the clipboard. That is how it knows that the text was taken; macOS does not say by which program. A second after that, zclack puts back what was on the clipboard before. If nothing has read the text after a second, the panel says so and keeps the text until you copy or dismiss it, or something reads it after all. If nothing reads it for about a minute more, it stays on the clipboard as an ordinary copy that clipboard managers may record, and your earlier contents are given up. Where zclack may not paste, it only copies the text (see [Permissions](#permissions)).
5. If a password field is active (macOS secure input), zclack never pastes. The text stays in the panel, in memory only (never in the draft), until you copy or dismiss it or quit; a new dictation covers it only for a while. If speech recognition fails in the middle of a dictation, zclack inserts nothing and keeps the words heard so far for you to copy. It saves them to history if history is on. A dictation during which a password field was active at any time is never saved to history. If the draft is on, they are also in the draft until you copy or dismiss them, unless a password field was active at any time during that dictation.
6. The audio is discarded. With history and the draft off (both are off by default), zclack writes neither your audio nor your text to disk. What they write when they are on is described under [History](#history-off-by-default) and [A draft while you speak](#a-draft-while-you-speak-off-by-default).

## Your clipboard

**zclack reads your clipboard only to put it back.** A paste replaces what is on it. So when a dictation starts, zclack reads what you had copied. After 5 seconds it asks for nothing more. If you copy something else while you speak, it reads that before the paste, for 0.2 seconds at most. It keeps up to 64 MB, in memory only, until the contents are back, are given up, or the dictation ends without a paste. What takes longer or is bigger does not come back, and the panel says so.

zclack does not read the clipboard if it may not paste at all, while a password field is active, or if macOS would ask you first or does not allow it. Contents marked as a password or temporary (your password manager's mark) are neither read nor put back: after a paste, zclack clears the clipboard instead, so no password is left behind.

In copy-only mode, in an app that macOS does not let zclack paste into, and when you press Copy in the panel or in History or choose Copy Last Dictation, the text is placed on the clipboard, kept to this Mac, without the temporary marker, so you can paste it. Your previous clipboard contents are not put back, and clipboard managers may record the text.

## What else zclack remembers

- **Settings** (hotkey, hotkey mode, cleanup switches, the joining switch, speech choice, which copy of a model to use, history switches, the draft switch) are kept in zclack's own preferences on this Mac. zclack also notes there that setup was finished (`setupFinished`) and, only across the restart during setup, which step to reopen (`setupStepAfterRestart`).
- **The last dictation's text** stays in memory for **Copy Last Dictation** (in the menu), until a later dictation has words or you quit. It is not offered for text that a password field blocked.
- **With the joining trial on,** zclack remembers in memory how the last text ended (at the end of a sentence or in the middle of one), which app it went to and when, and never the text itself for this.
- **Open at Login** is off by default. It is a switch in setup and in Settings → General. macOS keeps the setting, and you can also change it in System Settings.

## History (off by default)

History is off until you turn on **Save history** in Settings → Privacy.

**What is saved**, for each dictation that produced text, only while history is on:

- the date and time;
- the final text (what was pasted, copied, or left in the panel after an error);
- whether it was pasted, copied (also if nothing took it and it stayed on the clipboard), or not inserted;
- how long the microphone was on;
- whether Parakeet refined it and whether AI cleanup was on.

zclack does not save which app or window you dictated into. macOS itself does show the app: from macOS 27.3 on, its own list in the menu bar names the apps zclack pasted into, with the time. A dictation during which a password field is active (macOS secure input) is never saved, also if the field is gone again by the time you stop. zclack looks for this about ten times a second, so a password field that appears and goes between two looks is not noticed.

**Audio** is saved only if **Also save audio** is on as well. It can only be turned on while history is on, and turning history off turns it off. zclack keeps a copy of the same audio it is already transcribing; it never records more, longer, or at other times. Each recording is a WAV file (16 kHz, mono) next to the history. Only the first 10 minutes of a dictation's audio are kept (the limit does not shorten the text), and History says when a recording was cut.

**How long:**

- **Text** stays until you delete it.
- **Recordings** are deleted 30 days after the dictation, while **Delete recordings after 30 days** is on in Settings → Privacy. It is on by default. Only the audio goes, never the text.
- **Keep Recording** on an entry in History keeps that recording until you delete it. History shows until when each recording is kept.
- Turning the switch off stops all automatic deletion: every recording already saved loses its date and stays until you delete it. Turning it on again affects only recordings made from then on.
- Recordings made while the switch is off, and recordings saved by an earlier version of zclack, never expire by themselves.
- zclack removes expired recordings when it reads history and when it saves a dictation, so a file can stay somewhat past its date if zclack is not running or not used. The date comes from your Mac's clock: if the clock is set far ahead, recordings are deleted early.

When a new version of zclack changes the history database, it changes a copy first and replaces the old database only when the copy is complete. The copy is inside the history folder and is removed afterwards; if zclack is stopped during the replacement, it stays until the next open finishes it. If zclack finds recordings but no entries at all, it does not delete them: it moves them to `Audio set aside` in the history folder, where they stay until you delete them or **Delete All**.

**Where:** one folder in zclack's own sandbox container, `~/Library/Containers/dev.zclack.app/Data/Library/Application Support/History.noindex`. It holds the history database files (`History.store`, Apple's SwiftData, with its `History.store-wal` and `History.store-shm` companions) and an `Audio` folder. Besides your entries, the database keeps SwiftData's own change-tracking records: which entries were added, changed or deleted, and when, but not their text.

- **Never synced:** iCloud (CloudKit) sync is switched off explicitly for the database, and zclack has no network access. The privacy check reads zclack's source code, with comments and text in quotes ignored. It fails if any database configuration doesn't switch CloudKit off, if a database is created without such a configuration (SwiftData's default configuration could sync), or if the source imports CloudKit or uses Apple's iCloud sync classes.
- **Not backed up:** the folder is marked "exclude from backup", so Time Machine skips it and everything in it.
- **Not indexed:** the folder's `.noindex` name and a `.metadata_never_index` file keep Spotlight from indexing it.
- zclack does not encrypt the files itself; macOS protects them like other app data (and FileVault encrypts the disk, if it is on).

**Deleting:**

- In **History…** (in the menu, or **Show History…** in Settings → Privacy, while history is on or any history is stored): **Delete** removes an entry and its recording; **Delete Audio** removes only the recording; **Delete All…** removes everything. Deleting happens at once; nothing goes to the Trash. Copying an entry uses its **Copy** button, which keeps the text to this Mac like every zclack clipboard write.
- In Settings → Privacy: **Delete All History…**. Turning off **Save history** asks whether to keep or delete what was saved.
- **Delete All**, turning history off with **Delete**, deleting the last entry, and turning history off with nothing saved all remove the whole folder: every database file (including `-wal` and `-shm`), the change-tracking records and every recording. **Delete All** stays available whenever the folder exists, even if the database can't be opened.
- When you delete a single entry (and others remain), its row and recording are removed at once. macOS's database engine (SQLite) overwrites deleted text only where that costs no extra writing (its "fast" secure-delete mode), so the text of a long entry can remain in unused space inside `History.store`, and recent text can remain in `History.store-wal` while zclack is running, until SQLite reuses that space. SwiftData offers no way to make deletion overwrite everything or to compact (`VACUUM`) the file. Use **Delete All** to be sure nothing remains.

## A draft while you speak (off by default)

A crash or a power cut loses a dictation that is not finished, and text waiting in the panel. With **Keep a draft while you speak** in Settings → Privacy, zclack also puts that text in a file. While the switch is off, there is no such file and no folder for it.

**What is written:** the words of the dictation you are speaking, and text that was not pasted and waits in the panel, with the time of writing. No audio, and nothing about the app you dictate into. While you speak, the file is rewritten at most every two seconds, and only when the text changed.

**When it is removed:**

- The text of a dictation: as soon as it was pasted or copied, or the dictation ends without words.
- Text that was not pasted: when you copy or dismiss it in the panel, or something takes it from the clipboard after all, in the minute after the panel said that nothing took it. It stays through later dictations and when you quit zclack. After a crash or a quit, the next launch shows it in the panel, with Copy and Dismiss; zclack never pastes it by itself.
- Everything: as soon as you turn the switch off. The folder goes too.

**Password fields:** a dictation during which a password field is active (macOS secure input) leaves no draft. What was already written of it is removed, and nothing more of it is written. While you dictate, zclack looks for this about ten times a second, so a password field that appears and goes between two looks is not noticed. While an app keeps secure input on all the time, as a terminal's secure keyboard entry does, no drafts are written.

**Turning it on** applies from the next dictation.

**Where:** `~/Library/Containers/dev.zclack.app/Data/Library/Application Support/Draft.noindex/Draft.json`, readable by your user account only. Like the history folder, the folder is excluded from backups and kept out of Spotlight, and nothing syncs it. To look: `cat ~/Library/Containers/dev.zclack.app/Data/Library/Application\ Support/Draft.noindex/Draft.json`.

**What this does not do:** zclack does not encrypt the file (FileVault encrypts the disk, if it is on). Removing a file does not overwrite it, and a local snapshot of the disk taken while it existed can still hold it. The file is not forced to the disk at each write, so a power cut can lose the latest text, or the whole draft, and can bring back a draft that had just been removed. A crash just after a paste can leave the pasted text to be offered again.

## What zclack logs

zclack notes failures in macOS's own log, so that a problem can be looked into afterwards. The log stays on this Mac and zclack sends it nowhere. It never holds dictated text, audio, a path, a file name, your name, your computer's name or the name of an app.

**Events.** These are all of them:

- zclack started, with its version and build;
- an error, with where it happened and what kind of error it was (below);
- a dictation missed its stop deadline;
- the end of a dictation may be missing, because nothing had heard it when the deadline passed;
- macOS did not allow a paste into the app in front (not which app);
- nothing took a pasted text.

**Where an error happened** is one of: microphone start, microphone restart, microphone audio, recognition, speech model download, speech model reservation, speech model loading, refinement, hotkey, history, model import, model removal, model check, login item, restart.

**About an error**, only these fields are kept: the name of its type in the program, the name of its case (such as `modelMissing`, without any value the case carries), and macOS's domain and code for it. An error's own message is never read, because it can contain a path or a name. A domain that does not look like a system domain is written as `other`.

**Where and how long.** Each line goes to macOS's log under `dev.zclack.app`, with the time and process that macOS adds to every line. macOS decides how long to keep it, typically some days; zclack cannot read the lines back or delete them. zclack also keeps the last 100 events in memory, with their times, until you quit, for its diagnostics report. To read the log, in Terminal:

`/usr/bin/log show --last 1d --predicate 'subsystem == "dev.zclack.app"'`

(The full path matters: `log` alone is another command in zsh.)

A system report (sysdiagnose) that you make and send to Apple includes macOS's log, and so these lines.

**The diagnostics report.** Settings → About → **Diagnostics…** shows, as plain text, what a failure report needs: zclack's and macOS's versions, the Mac's model, chip and memory, the two permissions, the state of the engines, a few settings (not your hotkey's keys) and the recent events with their times. It holds no dictated text, path, file name, app name or name of you or your computer. zclack does not send it. **Copy** puts exactly the text you see on the clipboard, kept to this Mac.

**Lines from FluidAudio.** The library that runs the Parakeet and Silero models has its own log, under `com.fluidinference`. zclack sets it to keep only warnings and errors, and to print nothing on the console. macOS hides the parts of those lines that are filled in while running (they read `<private>`), unless private data logging has been switched on for this Mac; then they can include an error's description and the folder the models load from, which for an imported copy contains your account name. In FluidAudio 0.18.7 none of them contains dictated text: only its sliding-window recognizer logs text, below the level zclack keeps, and zclack does not use it. This was checked by running zclack's two models on test speech and reading every message.

## Permissions

- **Microphone:** to hear you while you dictate. zclack's setup window asks for it.
- **Files you choose (read only):** only when you click **Import Model…** and pick a folder. zclack can read that folder while it copies the model, then gives the access back; it can't see your other files, and it can't change or delete anything outside its own storage.
- **System & App Protection Override** (macOS 27.3 or later; **Device Control and Data Access** before that, and **Accessibility** before macOS 27): to paste the text into the app you are using. zclack sends ⌘V and nothing else; this is the right to post keyboard events. Without it, zclack copies the text and you press ⌘V yourself (copy-only mode). zclack also copies instead of pasting if the hotkey's keys are still held after half a second. From macOS 27.3 on, you can allow only the apps you dictate into, and zclack needs no more than that. If you allow every app instead, macOS lists what any app with that right could do, such as reading all your data and seeing what you type. zclack uses the right only to send ⌘V. Its sandbox also still keeps it away from your files, photos and mail, and off the network. Unless it may control every app, it asks macOS about the app in front before it pastes there. If you have not allowed that app, zclack copies the text, and the panel names the app. zclack keeps the name in memory only, until a later dictation has words or you quit. It never sees what is in the other app. In macOS's own list in the menu bar (macOS 27.3 or later), "Accessed TextEdit" means that zclack sent ⌘V to TextEdit, and nothing more.

## Check it yourself

- The easiest way needs no source code and no developer tools. Download the single file `Tools/verify-app.sh` from the project's repository and run it in Terminal: `bash verify-app.sh /Applications/Zclack.app`. It checks the signature, the permissions (entitlements), that no other code is inside the app, that it loads only parts of macOS, that nothing refers to Private Cloud Compute, that the app uses none of the known APIs for watching keys or reading other apps, and that the speech models match the fingerprints inside the app. Give it the project's `Tools/models/models.sha256` as a second argument to compare the models with the published list too. It only reads, and never goes online. At the end it says what it cannot show.
- See the app's permissions (entitlements). The only ones should be `com.apple.security.app-sandbox`, `com.apple.security.device.audio-input` and `com.apple.security.files.user-selected.read-only` (read access to a folder you pick for model import, nothing else):
  `codesign -d --entitlements - /Applications/Zclack.app`
- Run all the project's privacy checks from a copy of the source code: `Tools/ci/check-privacy.sh /Applications/Zclack.app`. With no path, it builds the app from source and checks that build. Some checks look at how the app is built, so they also need a source build in that copy (`Tools/ci/build-app.sh`). They run `verify-app.sh` on the app, and add what needs the source code and the build. The checks include comparing every bundled model file with `Tools/models/models.sha256` (and the import fingerprints inside the app with that same file), confirming that every clipboard write in the source is kept to this Mac, that only one source file writes a log (the one that takes no text), confirming in the source that every history database configuration switches iCloud sync off and that no source imports CloudKit or uses its sync classes, confirming that no source file and nothing in the app references Apple's Private Cloud Compute, and confirming that the app's source code uses none of the known APIs for watching keys or reading other apps.
- Watch network activity with any network monitor. zclack opens no connections.
- See the history folder (it exists only after you turned history on): `ls -la ~/Library/Containers/dev.zclack.app/Data/Library/Application\ Support/History.noindex`. Check that Time Machine skips it: `tmutil isexcluded ~/Library/Containers/dev.zclack.app/Data/Library/Application\ Support/History.noindex` should print `[Excluded]`.

Third-party code and models used by zclack, and their licenses, are listed in the app under Settings → About → **Acknowledgements…** and in `THIRD_PARTY_LICENSES.md`.
