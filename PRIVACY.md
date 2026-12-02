# Privacy

zclack turns your speech into text on your Mac. Privacy is the point of the app, not a setting.

**Current status (early development):** dictation works. Hold the hotkey (⌃⌥Space unless you change it in Settings), speak, and release to insert the text into the app you are using. You can import a copy of the speech models zclack already ships (see below). History does not exist yet; items marked *(planned)* describe it. This document is updated as each feature is built.

## What zclack promises

- **Your audio and text never leave your Mac.** Speech recognition and text cleanup run entirely on this computer.
- **zclack cannot connect to the internet.** It runs in Apple's App Sandbox without the network permission, so macOS blocks every network connection zclack itself makes. zclack's own code never downloads, uploads, or checks for updates: the model downloader zclack's developers use lives only in the developer tools, and the app you run contains no download routine of zclack's own. One library zclack uses (FluidAudio) contains its own model downloader. zclack switches it off at launch, and the sandbox would block it anyway.
- **AI cleanup stays on your Mac.** When AI cleanup is on, zclack asks Apple Intelligence's on-device model to tidy each stretch of text. zclack never uses Apple's Private Cloud Compute, so the text isn't sent to Apple's servers, and the privacy check fails the build if any of zclack's code or the app itself references it. Turn it off in the menu or in Settings → Cleanup (**AI Cleanup (Apple Intelligence)**); **Clean Up Text** turns off the rule-based tidy-up too.
- **zclack only hears the hotkey, not your typing.** The hotkey is registered with macOS, which tells zclack only when that key combination is pressed and released; zclack needs no Input Monitoring permission. The hotkey recorder in Settings reads the keys you press only while zclack's Settings window is in front and you are recording a shortcut. Your settings (hotkey, cleanup switches, speech choice) are kept in zclack's own preferences on this Mac.
- **No tracking.** No analytics, telemetry, crash-reporting services, or advertising identifiers.
- **Models stay local.** zclack never fetches models itself. The Parakeet speech model and the Silero voice-activity model ship inside the app, and the project's privacy check confirms the bundled files match a published list of fingerprints (`Tools/models/models.sha256`).
- **Models you import are checked, and only read from the folder you choose.** Settings → Speech → **Import Model…** lets you pick a model folder. zclack can read that folder (only that folder, and only while it imports it: macOS grants this when you choose it, and zclack gives it back when the import ends), copies it into zclack's own storage on this Mac (`~/Library/Containers/dev.zclack.app/Data/Library/Application Support/Models`), and uses the copy only if every file matches the fingerprints shipped inside the app, the same list as `Tools/models/models.sha256`. A folder with an unknown, missing or different file is refused and nothing is kept. zclack can import only the models it already ships (Parakeet TDT 0.6B v3 and Silero VAD); nothing is downloaded, and zclack never changes or deletes the folder you chose. **Remove** in Settings deletes zclack's copy.
- **Apple's speech model is downloaded by macOS, and only if you agree.** zclack uses Apple's on-device speech recognizer. If macOS doesn't have the English model yet, zclack's setup window asks first. macOS (not zclack) then downloads it from Apple once and keeps it for zclack's use. After that, everything works offline.
- **History is off by default.** *(planned)* When the history feature arrives, transcripts (and, separately, audio) will be saved only if you turn it on. They will stay on this Mac, excluded from backups and sync, and you will be able to delete one entry or everything.

## What zclack does while you dictate

1. Audio from your microphone is held in memory only while you are dictating. macOS shows its microphone indicator during that time. Between dictations zclack keeps its audio engine prepared so the next dictation starts sooner, but the microphone stays off: nothing is captured and macOS shows no indicator (checked with the built-in microphone). zclack does not prepare a Bluetooth microphone (such as AirPods) ahead of time, and stops preparing if you turn off its microphone access.
2. Apple's on-device recognizer shows live text in a small panel. The Parakeet model then refines each sentence.
3. If cleanup is on, zclack's rules tidy each refined sentence, and the whole text once more when you finish (filler words like "um", spacing, capitals, spoken "new line" and "new paragraph"). Then, if AI cleanup is on, Apple Intelligence on this Mac removes false starts and repeated words. Its result is used only if it keeps your numbers, names and negations and changes little; otherwise the rules' text is used.
4. When you finish, the final text is placed on the clipboard, kept to this Mac (never shared to your other devices through Universal Clipboard), marked as temporary so clipboard managers that honor the marker skip it, and pasted into the app you are typing in. About a second later, your previous clipboard contents are put back (at once, if you start pasting another dictation sooner). If you had copied a password (marked concealed by your password manager), zclack does not put it back, so your password manager's auto-clear still works.
5. If a password field is active (macOS secure input), zclack never pastes. The text stays in the panel for you to copy or dismiss.
6. The audio is discarded. Your audio and text are never written to disk.

## Permissions

- **Microphone:** to hear you while you dictate. zclack's setup window asks for it.
- **Files you choose (read only):** only when you click **Import Model…** and pick a folder. zclack can read that folder while it copies the model, then gives the access back; it can't see your other files, and it can't change or delete anything outside its own storage.
- **Device Control and Data Access (Accessibility on older macOS):** to paste the text into the app you are using (zclack sends ⌘V; this is the right to post keyboard events). Without it, zclack copies the text and you press ⌘V yourself (copy-only mode). zclack also copies instead of pasting if the hotkey's keys are still held after half a second.

In copy-only mode, and when you press Copy in the panel, the text is placed on the clipboard, kept to this Mac, without the temporary marker, so you can paste it. Your previous clipboard contents are not put back, and clipboard managers may record the text.

## Check it yourself

- See the app's permissions (entitlements). The only ones should be `com.apple.security.app-sandbox`, `com.apple.security.device.audio-input` and `com.apple.security.files.user-selected.read-only` (read access to a folder you pick for model import, nothing else):
  `codesign -d --entitlements - /Applications/Zclack.app`
- Run the project's own privacy checks from a copy of the source code: `Tools/ci/check-privacy.sh /Applications/Zclack.app`. With no path, it builds the app from source and checks that build. Some checks look at how the app is built, so they also need a source build in that copy (`Tools/ci/build-app.sh`). The checks include comparing every bundled model file with `Tools/models/models.sha256` (and the import fingerprints inside the app with that same file), confirming that every clipboard write in the source is kept to this Mac, and confirming that no source file and nothing in the app references Apple's Private Cloud Compute.
- Watch network activity with any network monitor. zclack opens no connections.

Third-party code and models used by zclack, and their licenses, are listed in the app under **Acknowledgements** and in `THIRD_PARTY_LICENSES.md`.
