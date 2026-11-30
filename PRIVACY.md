# Privacy

zclack turns your speech into text on your Mac. Privacy is the point of the app, not a setting.

**Current status (early development):** dictation works. Hold ⌃⌥Space, speak, and release to insert the text into the app you are using. History and model import do not exist yet; items marked *(planned)* describe them. This document is updated as each feature is built.

## What zclack promises

- **Your audio and text never leave your Mac.** Speech recognition runs entirely on this computer.
- **zclack cannot connect to the internet.** It runs in Apple's App Sandbox without the network permission, so macOS blocks every network connection zclack itself makes. zclack's own code never downloads, uploads, or checks for updates: the model downloader zclack's developers use lives only in the developer tools, and the app you run contains no download routine of zclack's own. One library zclack uses (FluidAudio) contains its own model downloader. zclack switches it off at launch, and the sandbox would block it anyway.
- **No tracking.** No analytics, telemetry, crash-reporting services, or advertising identifiers.
- **Models stay local.** zclack never fetches models itself. The Parakeet speech model and the Silero voice-activity model ship inside the app, and the project's privacy check confirms the bundled files match a published list of fingerprints (`Tools/models/models.sha256`). *(planned)* Models you import will be copied into the app's own folder and checked against known fingerprints.
- **Apple's speech model is downloaded by macOS, and only if you agree.** zclack uses Apple's on-device speech recognizer. If macOS doesn't have the English model yet, zclack's setup window asks first. macOS (not zclack) then downloads it from Apple once and keeps it for zclack's use. After that, everything works offline.
- **History is off by default.** *(planned)* When the history feature arrives, transcripts (and, separately, audio) will be saved only if you turn it on. They will stay on this Mac, excluded from backups and sync, and you will be able to delete one entry or everything.

## What zclack does while you dictate

1. Audio from your microphone is held in memory only while you are dictating. macOS shows its microphone indicator during that time.
2. Apple's on-device recognizer shows live text in a small panel. The Parakeet model then refines each sentence.
3. When you finish, the final text is placed on the clipboard, marked as temporary so clipboard managers that honor the marker skip it, and pasted into the app you are typing in. About a second later, your previous clipboard contents are put back. If you had copied a password (marked concealed by your password manager), zclack does not put it back, so your password manager's auto-clear still works.
4. If a password field is active (macOS secure input), zclack never pastes. The text stays in the panel for you to copy or dismiss.
5. The audio is discarded. Your audio and text are never written to disk.

## Permissions

- **Microphone:** to hear you while you dictate. zclack's setup window asks for it.
- **Accessibility:** to paste the text into the app you are using (zclack sends ⌘V). Without it, zclack copies the text and you press ⌘V yourself (copy-only mode).

## Check it yourself

- See the app's permissions (entitlements). The only ones should be `com.apple.security.app-sandbox` and `com.apple.security.device.audio-input`:
  `codesign -d --entitlements - /Applications/Zclack.app`
- Run the project's own privacy checks from a copy of the source code: `Tools/ci/check-privacy.sh /Applications/Zclack.app`. With no path, it builds the app from source and checks that build. Some checks look at how the app is built, so they also need a source build in that copy (`Tools/ci/build-app.sh`). The checks include comparing every bundled model file with `Tools/models/models.sha256`.
- Watch network activity with any network monitor. zclack opens no connections.

Third-party code and models used by zclack, and their licenses, are listed in the app under **Acknowledgements** and in `THIRD_PARTY_LICENSES.md`.
