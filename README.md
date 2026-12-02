# zclack (zero clack)

Private, offline live dictation for macOS. Words appear instantly as you speak, are refined in place by a stronger on-device model, and are pasted into the app you're typing in. No audio or text ever leaves your Mac. See [PRIVACY.md](PRIVACY.md).

Status: early development. Dictation works (hotkey, live panel, Apple + Parakeet, text cleanup, paste, Settings with a configurable hotkey, opt-in local history, verified model import).

## How it works

- Pass 1 (live): Apple `SpeechAnalyzer` streams gray hypothesis text.
- Pass 2 (revision): Silero VAD closes each utterance, and Parakeet TDT 0.6B v3 (via FluidAudio) re-transcribes it as confirmed text.
- Pass 3 (cleanup): rules remove fillers ("um", "so yeah"), fix spacing and capitals, and turn a spoken "new line" or "new paragraph" into a line break, as each segment arrives, and drop a restart that a pause split across two segments ("I want to. / I want to say thanks.", ADR-013). Then, if available and on, Apple Intelligence's on-device model removes false starts and restarts, kept only when a guard confirms it changed little and kept every number, name and negation. Never Private Cloud Compute. See ADR-010 in [DECISIONS.md](DECISIONS.md) and [docs/cleanup/2026-11-30-eval.md](docs/cleanup/2026-11-30-eval.md).

The stack was chosen by a measured spike. See [docs/spike/report.md](docs/spike/report.md) and ADR-008 in [DECISIONS.md](DECISIONS.md).

## Repository layout

| Path | What |
|---|---|
| `App/` | macOS menu-bar app (SwiftUI), generated into an Xcode project by XcodeGen |
| `Packages/ZclackCore` | UI-independent pipeline logic and audio I/O |
| `Packages/ZclackEngines` | Engine adapters: Apple Speech, FluidAudio (Parakeet + Silero), Apple Intelligence (on-device text cleanup), WhisperKit (spike only), and the dev-only model downloader `FluidModelDownload` (not linked into the app) |
| `Tools/spike` | Evaluation harness used to choose the speech stack and to measure text cleanup |
| `Tools/axprobe` | Text-insertion probe (sandboxed vs not) |
| `Tools/ci` | Privacy and license checks |
| `docs/` | Design spec, plans, spike report |

## Requirements

- Apple Silicon Mac, macOS 26 or later
- Xcode 27.2 or later (selected per command with `DEVELOPER_DIR`; see below)
- XcodeGen: `brew install xcodegen`

If `swift` on your PATH comes from swiftly or another toolchain, it may shadow Xcode's. Run Swift commands as `xcrun swift …` with `DEVELOPER_DIR` set.

## Build and run

The app bundles the Parakeet and Silero models, so a build needs them on disk once. The fetch is a dev-only step that uses the network; the app itself never does.

```bash
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
xcrun swift run --package-path Tools/spike zclack-spike fetch-models   # once
Tools/ci/build-app.sh                                                  # checks models against Tools/models/models.sha256, builds Release
open build/DerivedData/Build/Products/Release/Zclack.app
```

For Xcode: run `Tools/models/stage-models.sh` once, then `xcodegen generate` and `open Zclack.xcodeproj`.

## Using zclack

1. On first launch the setup window asks for the microphone and Accessibility permissions, and for your OK before macOS downloads Apple's speech model. Accessibility is optional: without it, zclack copies the text and you press ⌘V yourself. On macOS 27 the Accessibility list is System Settings → Privacy & Security → **Device Control and Data Access** (called **Accessibility** on older macOS). **Allow…** adds zclack to that list and shows macOS's prompt; turn zclack on there. If zclack is not listed, click **+** below the list, choose the `Zclack.app` you run (`Tools/ci/build-app.sh` prints its path; Xcode builds are under `build/DerivedData/Build/Products/Debug` or Xcode's own DerivedData folder), and turn it on.
2. Hold the hotkey (⌃⌥Space unless you change it) and speak. Live text appears in a panel at the bottom of the screen and is refined as you pause. If macOS also uses the hotkey (⌃⌥Space is its "Select next source in Input menu" shortcut), zclack's menu and Settings tell you how to turn that off.
3. Release to paste the text into the app you were typing in. The menu-bar icon switches between hold-to-talk and press-to-toggle.
   If you switch microphones mid-dictation (AirPods connected or removed, a new default input), zclack carries on with the new one. If no microphone is left, or it can't switch, the dictation ends there: the text heard so far is pasted (or copied) and the panel says why.
4. The menu has two cleanup toggles, both on by default: **Clean Up Text** (the rules) and **AI Cleanup (Apple Intelligence)** (the on-device model; disabled when Apple Intelligence is unavailable on this Mac). After you release and the speech models finish, zclack waits at most 0.8 s for AI cleanup still running; anything later keeps the rules' text.
5. **Settings…** in the menu (⌘, while the menu is open) has four tabs:
   - **General:** click the hotkey, then press the new shortcut. It needs ⌃, ⌥ or ⌘ (or is a function key on its own), and ⌘ alone with V, C, X, Z, A, Q or W is refused (zclack pastes with ⌘V); Esc cancels and **Reset to ⌃⌥Space** goes back to the default. If another app already uses the shortcut, zclack keeps the old one and says so. Also hold-to-talk or press-to-toggle.
   - **Cleanup:** the same two toggles as the menu, with whether Apple Intelligence is available.
   - **Speech:** **Parakeet (best accuracy)**, the default, or **Apple only (fastest)**: Apple's recognizer alone, with no Parakeet refinement and no AI cleanup. Applies from the next dictation.
     Below it, **Models** lists each model's copies (inside the app, imported) and the one in use. **Import Model…** asks for a model folder (for example `~/Library/Application Support/zclack-spike/Models/parakeet-tdt-0.6b-v3`, from `fetch-models`), copies it into zclack's container and checks every file against the fingerprints shipped in the app (ADR-016); a folder with an unknown, missing or different file is refused with the reason. Only the models zclack ships (Parakeet TDT 0.6B v3, Silero VAD) can be imported. A successful import becomes the copy in use; **Use** switches between copies and **Remove** deletes an imported one. This also lets a build made without staged models get them.
   - **Privacy:** **Save history** and **Also save audio**, both off by default, and **Delete All History…**; also opens the privacy notice and the acknowledgements. Turning history off asks whether to keep or delete what was saved.
6. With history on, **History…** in the menu lists your dictations, newest first, with search, Copy and Delete (and Play and Delete Audio for entries with audio). History stays on this Mac, is never synced or backed up, and never records which app you dictated into. See `PRIVACY.md`.

## Stable local signing

macOS remembers the microphone and Accessibility (Device Control and Data Access on macOS 27) permissions per code signature. The default ad-hoc signature changes on every build, so macOS asks again after each rebuild, and an ad-hoc build must be re-added to Device Control and Data Access each time (remove the old zclack entry with **−**, then add the new build with **+**). To keep the permissions, sign with a self-signed certificate:

1. Open Keychain Access and choose **Keychain Access → Certificate Assistant → Create a Certificate…**.
2. Name it `zclack Local Signing`, set Identity Type to **Self Signed Root** and Certificate Type to **Code Signing**, then click Create.
3. Confirm it is a code-signing identity: `security find-identity -p codesigning` should list `zclack Local Signing`. If it is missing, or the build still reports `No certificate matching 'zclack Local Signing' found`, open the certificate in Keychain Access, expand **Trust**, set **Code Signing** to **Always Trust**, close the window (enter your password), and check again.
4. Build with it:

```bash
export ZCLACK_SIGN_IDENTITY="zclack Local Signing"
Tools/ci/build-app.sh
```

`ZCLACK_SIGN_IDENTITY` only applies to `Tools/ci/build-app.sh`. Builds from Xcode or `xcodebuild test` stay ad-hoc signed, so permissions granted to those builds reset on every rebuild.

The certificate stays in your keychain and is never uploaded anywhere. The privacy checks pass with either signature.

## Test and verify

```bash
Tools/ci/run-all.sh
```

This builds the Release app once, then runs:

- **Package and app tests.** One app test confirms FluidAudio's offline mode is on after a real app launch.
- **Privacy checks** (`Tools/ci/check-privacy.sh`) on the Release app: the code signature is valid; the entitlements are exactly App Sandbox, audio input and user-selected read-only file access (for model import, ADR-016), each on (any other key, including any network entitlement, read-write file access or bookmarks, fails); hardened runtime is on; the bundle contains no code besides the main executable (named by `CFBundleExecutable`, every architecture checked), which links only system libraries; the app depends on exactly five package products (`ZclackCore`, `ZclackAudio`, `AppleSpeechEngine`, `FluidAudioEngine` and `AppleIntelligenceEngine`), and its Release link inputs contain no WhisperKit or dev-downloader code; no source (app, packages, spike) names Private Cloud Compute and the executable references it neither as a symbol nor as a string, every architecture (Apple Intelligence stays on this Mac; the check fails if a tool fails); the launch code calls `AppBootstrap.run()`, which calls `FluidOffline.enforce()`; the bundled model files are exactly those in `Tools/models/models.sha256`, each with its recorded SHA-256 (no extra files, symlinks or executable files); and the import manifest in the app (`models.sha256`, `models.json`) is byte for byte `Tools/models`.
- **License check** (`Tools/ci/check-licenses.sh`): every remote package in the committed `Package.resolved` files and in the app's own package resolution has a row in `THIRD_PARTY_LICENSES.md` with the same source URL, and every importable model in `Tools/models/models.json` has a row naming its license. Binary targets fetched by URL and vendored sources are not visible to it; they are covered by hand in the register.
- **Check self-test** (`Tools/ci/test-checks.sh`): plants one violation per check in a copy of the app or its inputs and confirms the check fails with the expected message.

## Licensing

zclack only uses dependencies and models under permissive licenses, plus owner-approved exceptions recorded in `DECISIONS.md` (CC-BY-4.0 for the Parakeet weights). See `THIRD_PARTY_LICENSES.md`.
