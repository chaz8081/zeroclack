# Privacy

zclack turns your speech into text on your Mac. Privacy is the point of the app, not a setting.

**Current status (early development):** the app shell exists, but dictation does not yet. Today zclack shows a menu-bar icon with Privacy and Acknowledgements windows, and it never records audio. The promises below are what every version of zclack, including today's, is built to keep. Items marked *(planned)* describe features that don't exist yet; this document will be updated as each one is built.

## What zclack promises

- **Your audio and text never leave your Mac.** Speech recognition runs entirely on this computer.
- **zclack cannot connect to the internet.** It runs in Apple's App Sandbox without the network permission, so macOS blocks every network connection zclack itself makes. zclack's own code never downloads, uploads, or checks for updates: the model downloader zclack's developers use lives only in the developer tools, and the app you run contains no download routine of zclack's own. One library zclack uses (FluidAudio) contains its own model downloader. zclack switches it off at launch, and the sandbox would block it anyway.
- **No tracking.** No analytics, telemetry, crash-reporting services, or advertising identifiers.
- **Models stay local.** zclack never fetches models itself. *(planned)* The Parakeet speech model will ship inside the app. Models you import will be copied into the app's own folder and checked against known fingerprints.
- **Apple's speech model is downloaded by macOS, and only if you agree.** *(planned)* zclack will use Apple's on-device speech recognizer. If macOS doesn't have the English model yet, zclack will ask first. macOS (not zclack) then downloads it from Apple once and keeps it for zclack's use. After that, everything works offline.
- **History is off by default.** *(planned)* When the history feature arrives, transcripts (and, separately, audio) will be saved only if you turn it on. They will stay on this Mac, excluded from backups and sync, and you will be able to delete one entry or everything.

## What zclack will do while you dictate *(planned)*

1. Audio from your microphone is held in memory only while you are dictating.
2. Apple's on-device recognizer shows live text. The Parakeet model then refines each sentence.
3. When you finish, the final text is placed on the clipboard and pasted into the app you are typing in. Your previous clipboard contents are put back right afterward.
4. The audio is discarded. With history off, nothing is written to disk.

## Permissions

- **Microphone:** to hear you while you dictate. The app declares this permission today, but macOS will only ask you once dictation exists and you first use it.
- **Accessibility** *(planned)*: to paste the text into the app you are using. zclack will ask for it when paste-insertion is added.

## Check it yourself

- See the app's permissions (entitlements). The only ones should be `com.apple.security.app-sandbox` and `com.apple.security.device.audio-input`:
  `codesign -d --entitlements - /Applications/Zclack.app`
- Run the project's own privacy checks from a copy of the source code: `Tools/ci/check-privacy.sh /Applications/Zclack.app`. With no path, it builds the app from source and checks that build. Some checks look at how the app is built, so they also need a source build in that copy (`Tools/ci/build-app.sh`).
- Watch network activity with any network monitor. zclack opens no connections.

Third-party code and models used by zclack, and their licenses, are listed in the app under **Acknowledgements** and in `THIRD_PARTY_LICENSES.md`.
