# Changelog

What changed in zclack that you can notice when you use it. The layout follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

Settings → About shows your copy's version and build, such as "0.2.0 (313)". The version is set by hand and changes rarely. The build number is how many Git commits your copy was built from, so of two copies with the same version, the higher build is the newer one.

There are no releases and no Git tags. What is listed under Unreleased is in `main`: you get it when you [update from source](docs/user-guide/install.md#update).

## [Unreleased]

### Added

- One command installs, updates or uninstalls zclack, after checking what it needs and running the privacy checks. `task doctor` and `task version` show what is missing and whether your copy is up to date.
- Setup now guides you through one step at a time, and ends with your first dictation.
- Open at Login.
- A level meter in the dictation panel.
- A trial setting, off by default, that joins dictations made in a row.
- zclack asks before it quits during a dictation or while unpasted text is waiting.
- The panel says when the end of a dictation may be missing.
- Settings says which character an ⌥ hotkey takes away from typing, and when an imported model failed its check.
- The menu shows the version and build.
- A switch in Settings → Privacy, off by default, that keeps a draft of your words while you speak. After a crash or a quit, zclack offers the text again.
- Settings → About → **Diagnostics…** shows what a problem report needs, to read and copy. zclack now notes failures in macOS's log, without any dictated text.
- The panel says when nothing took your text, and when macOS does not let zclack paste into the app you are in (macOS 27.3 or later). The text is then on the clipboard.
- Setup explains the paste permission of macOS 27.3, where you choose the apps zclack may paste into.
- Saved recordings are deleted after 30 days. **Keep Recording** in History keeps one, and a switch in Settings → Privacy turns this off. Recordings you saved before stay.
- History says until when a recording is kept, and when it was cut.
- Settings → About says how old your copy's source code is, and **What's New…** opens this list in your browser.
- `Tools/verify-app.sh` checks an installed app's privacy promises without the source code or developer tools.

### Changed

- The dictation panel is smaller, with clearer states and wording.
- The menu is shorter and shows one thing to fix at a time.
- Settings is reorganized, with the permissions and a new About tab.
- Allowing zclack to paste no longer needs a restart in the usual case.
- zclack's own code is now under the Apache License 2.0.
- The privacy and license pages inside the app are laid out with headings, lists, tables and working links.
- Only the first 10 minutes of a dictation's audio are saved to history. The text is still complete.
- "Pasted" now means that something took the text, not only that zclack sent ⌘V.
- zclack does not read a copied password at all any more, and the panel says when it could not put your clipboard back.

### Fixed

- Fewer words are lost in speech that runs longer than 15 seconds without a pause.
- Apple's words now fill a phrase of three or more words that the second model skips.
- Words nobody said, such as "Yeah.", are no longer added at the end of a very long stretch of speech.
- AI cleanup can no longer add a word.
- Fewer repeated words and broken sentences around a pause. A word said again after a pause is written once.
- An answer after a question and a new line is no longer removed.
- Unpasted text stays until you copy or dismiss it, also when you dictate again or a dictation fails to start.
- Text heard while a password field was active is still treated that way when recognition fails.
- Settings opens in front of the app you are in.
- Errors from the microphone and from recognition are plain sentences.
- An app that is slow to paste gets your words, not what you had copied before.
- An app that is slow to hand over what you copied no longer holds up the paste.
- Typing in the History window's search field no longer stalls with a long history.
- The speech library no longer writes its progress messages to macOS's log or the console.
- Opening another copy of zclack, outside your Applications folder, no longer makes that copy the one that opens at login.
- Pasting works when you allow zclack to control only the apps you choose (macOS 27.3 or later).

## [0.2.0] - 2026-12-22

The first version listed here.

### Added

- Dictation into the app you are typing in: hold the hotkey or press it to start and stop, see the words as you speak, and get the text pasted. Everything runs on your Mac.
- Apple's recognizer for the live words, and Parakeet to refine them. An Apple-only mode is faster and less accurate.
- Cleanup of fillers, spacing and capitals, spoken "new line" and "new paragraph", numbers written as digits, and optional AI cleanup with Apple Intelligence.
- Your clipboard is put back after the paste. zclack never pastes into a password field. Without the permission to paste, it copies the text.
- A dictation carries on when you switch microphones.
- A configurable hotkey.
- History, off by default, with a separate switch for audio.
- Import of the speech models that zclack ships with, checked file by file.
- An app icon.
