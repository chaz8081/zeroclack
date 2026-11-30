# Privacy

zclack turns your speech into text on your Mac. Privacy is the point of the app, not a setting.

## What zclack promises

- **Your audio and text never leave your Mac.** Speech recognition runs entirely on this computer.
- **zclack cannot connect to the internet.** It runs in Apple's App Sandbox without the network permission, so macOS blocks every connection it might try. No zclack code path downloads, uploads, or checks for updates.
- **No tracking.** No analytics, telemetry, crash-reporting services, or advertising identifiers.
- **Models stay local.** The Parakeet speech model will ship inside the app (once bundled). Models you import are copied into the app's own folder and checked against known fingerprints. zclack never fetches models itself.
- **Apple's speech model is downloaded by macOS, and only if you agree.** zclack uses Apple's on-device speech recognizer. If macOS doesn't have the English model yet, zclack asks first. macOS (not zclack) then downloads it from Apple once and keeps it for zclack's use. After that, everything works offline.
- **History is off by default.** When the history feature arrives, transcripts (and, separately, audio) will be saved only if you turn it on. They will stay on this Mac, excluded from backups and sync, and you will be able to delete one entry or everything.

## What zclack does while you dictate

1. Audio from your microphone is held in memory only while you are dictating.
2. Apple's on-device recognizer shows live text. The Parakeet model then refines each sentence.
3. When you finish, the final text is placed on the clipboard and pasted into the app you are typing in. Your previous clipboard contents are put back right afterward.
4. The audio is discarded. With history off, nothing is written to disk.

## Permissions zclack asks for

- **Microphone:** to hear you while you dictate.
- **Accessibility:** to paste the text into the app you are using.

## Check it yourself

- See the app's permissions (entitlements). The only ones should be `com.apple.security.app-sandbox` and `com.apple.security.device.audio-input`:
  `codesign -d --entitlements - /Applications/Zclack.app`
- Run the project's own privacy checks from the source code: `Tools/ci/check-privacy.sh`
- Watch network activity with any network monitor while dictating. zclack opens no connections.

Third-party code and models used by zclack, and their licenses, are listed in the app under **Acknowledgements** and in `THIRD_PARTY_LICENSES.md`.
