# zclack (zero clack)

Private, offline live dictation for macOS. Words appear instantly as you speak, are refined in place by a stronger on-device model, and are pasted into the app you're typing in. No audio or text ever leaves your Mac. See [PRIVACY.md](PRIVACY.md).

Status: early development, for personal use. You build it from this source code with one command.

## Install

You need:

- a Mac with Apple Silicon and macOS 26 or later;
- Xcode 27.2 or later, in `/Applications/Xcode.app`, opened once after installing it;
- XcodeGen;
- permission to write to `/Applications`: an administrator account is enough, and nothing here uses `sudo`;
- a signing certificate named `zclack Local Signing` (see [Signing certificate](#signing-certificate); you create it once).

The commands below use [Task](https://taskfile.dev), a small command runner, and [Homebrew](https://brew.sh). Install Task once:

```bash
brew install go-task
```

Then, in the folder that holds this source code, install XcodeGen if it is missing, and see what is left to do by hand (Xcode and the certificate):

```bash
task setup
```

When nothing is marked `FIX`, install zclack:

```bash
task install
```

Without Task, run `brew install xcodegen` and then `Tools/install.sh`. `task` on its own lists every task:

| Task | Does | Without Task |
|---|---|---|
| `task setup` | Installs XcodeGen, then checks what installing needs | `Tools/doctor.sh --prerequisites` (checks only) |
| `task install` | Builds, checks and installs zclack | `Tools/install.sh` |
| `task update` | Pulls newer source code if the branch has a remote, then installs it if it differs | `git pull`, `Tools/install.sh` |
| `task uninstall` | Removes zclack | `Tools/install.sh --uninstall` |
| `task version` | Compares the installed version with this source code | `Tools/install.sh --version` |
| `task doctor` | Checks the tools, certificate, speech models and installed app; changes nothing | `Tools/doctor.sh` |
| `task test` | Runs every test and check, in one to two minutes once everything has been built | `Tools/ci/run-all.sh` |

The install script does this, in order:

1. Checks the list above. If something is missing, it lists everything to fix and changes nothing. An older Xcode is only a note.
2. If the speech models are not on this Mac yet, tells you they are about 470 MB from huggingface.co, and asks `Download them now? [y/N]`. Anything but yes stops the script. The models are saved in `~/Library/Application Support/zclack-spike/Models`.
3. Builds zclack and signs it. This takes a few minutes the first time. The first build also fetches the source of the libraries zclack uses from GitHub. macOS may ask for your keychain password so that the build can use the certificate.
4. Runs the privacy checks on the app it is about to install. If they fail, nothing is installed.
5. If zclack is running, from any folder, says so and waits: `Finish any dictation, then press Return to quit zclack and install.` If you quit zclack yourself instead, the script carries on. Ctrl-C (or typing anything before Return) stops, and nothing changes. Without a terminal to press Return in, the script stops too.
6. Puts the new app at `/Applications/Zclack.app`, replacing the one there. If the replacement fails, the old app stays.
7. Removes the copy left in the build folder and opens the installed app.

On a first install, zclack then guides you through setup.

### Update

```bash
task update
```

Settings, history and imported models are kept. macOS should keep the permissions too, because the app's identifier and certificate stay the same.

The menu's **About zclack** item shows the version and build number you have. To compare it with the source code in this folder:

```bash
task version
```

It changes nothing. The build number counts git commits, so changes that are not committed yet don't show.

### Uninstall

If you turned on **Open at Login**, turn it off first: the script can't. If you forget, remove zclack under System Settings → General → Login Items. Then run:

```bash
task uninstall
```

If zclack is running, it waits for Return before quitting it, as the install does. It removes `/Applications/Zclack.app`. It then asks whether to delete your settings, history and imported models permanently (`~/Library/Containers/dev.zclack.app`). The default is No, which keeps them. If macOS refuses to delete that folder, the script tells you how to move it to the Trash in Finder.

It does not remove the signing certificate, the downloaded speech models in `~/Library/Application Support/zclack-spike`, or Apple's speech model.

## Signing certificate

macOS remembers the microphone and paste permissions for each code signature. A self-signed certificate keeps that signature the same from one build to the next. `Tools/install.sh` requires it. Create it once, before the first install:

1. Open Keychain Access and choose **Keychain Access → Certificate Assistant → Create a Certificate…**.
2. Name it `zclack Local Signing`, set Identity Type to **Self Signed Root** and Certificate Type to **Code Signing**, then click Create.
3. Check that macOS treats it as a valid code-signing identity:

```bash
security find-identity -v -p codesigning
```

The output must list `zclack Local Signing` and report at least `1 valid identities found`.

If Keychain Access shows the certificate but the command reports `0 valid identities found`, the certificate is installed but is not trusted for code signing. Double-click the certificate in Keychain Access, expand **Trust**, set only **Code Signing** to **Always Trust**, and close the window (enter your password). Leave the other trust settings unchanged. Then run the command again.

You can run `Tools/doctor.sh --prerequisites` to check the certificate and the other installation requirements.

The certificate stays in your keychain and is never uploaded anywhere. To use a certificate with another name, set `ZCLACK_SIGN_IDENTITY` to that name when you run the script.

## Using zclack

zclack lives in the menu bar. It has no Dock icon.

### First run

A window titled **Set Up zclack** walks through four steps. Steps already done are passed over.

1. **Let zclack hear you.** Click **Allow Microphone**. If access was refused before, the button is **Open System Settings**.
2. **Get Apple's speech model.** Click **Download**. macOS downloads it from Apple, once. **Try Again** appears if it fails.
3. **Let zclack paste for you.** Click **Open System Settings** and turn on **zclack** under Privacy & Security → **Device Control and Data Access** (**Accessibility** on older macOS). If macOS shows a message first, click **Open System Settings** there too. If zclack is not listed, click **+** below the list and choose it in your Applications folder. The setup window stays in view at the right edge of the screen and continues by itself once zclack is on. If it doesn't, click **Restart zclack** (greyed out during a dictation); setup then continues where it was. **Skip, I'll Press ⌘V** leaves this off: zclack then copies your words and you paste them yourself.
4. **Try it.** Dictate into the text field. **Open at Login** is here, off by default. Click **Done**.

Setup opens at each launch until you click **Done** once. After that it opens only when the microphone or the speech model is missing.

### Dictating

Hold the hotkey (⌃⌥Space unless you change it), speak, and let go. The text is pasted into the app you were typing in.

A small panel at the bottom of the screen shows what is happening:

- **Listening**, then your words as they arrive. Grey words may still change. **Stop** is always there.
- **Finishing**, then **Pasted**. "Pasted" means zclack sent ⌘V; macOS does not say whether the app accepted it.
- **Didn't catch that** when there were no words.
- **Copied. Press ⌘V to paste.** when zclack could not paste.
- **Not pasted: a password field is active.** with **Copy** and **Dismiss**.
- **Basic accuracy** while the better speech model is still loading (about 20 seconds after a launch) or is unavailable.

If you change microphones in the middle of a dictation (AirPods connected or removed, a new default input), zclack carries on with the new one. If it can't, the dictation ends, the text heard so far is pasted or copied, and the panel says why.

### The menu

- The first line is the state, for example **Ready**, **Ready (copies only)** or **Listening**.
- When something needs you, one more item appears under it: **Finish Setup…**, **Choose Another Hotkey…** or **Fix Hotkey Conflict…**. ⌃⌥Space is also macOS's "Select next source in Input menu" shortcut; if that is on, this item leads to the instructions.
- **Start Dictation** (with the hotkey in its name) or **Stop Dictation**.
- **Copy Last Dictation** copies the last text again. zclack keeps it in memory only, until the next dictation or until you quit. It is greyed out for text that a password field blocked.
- **History…**, while history is on or saved history exists. It lists dictations newest first, with search, **Copy** and **Delete** (and play and **Delete Audio** for entries with audio).
- **Settings…** (⌘,), **About zclack** with the version and build number, and **Quit zclack** (⌘Q). **About zclack** opens Settings → About.

The menu-bar icon is a waveform. It changes while you dictate, and shows a warning mark when setup is needed or the hotkey does not work.

### Settings

- **General:** the dictation hotkey, **Hold to Talk** or **Press to Toggle**, **Open at Login** (only for the copy in your Applications folder), the two permissions with an **Allow…** button when one is off, and **Run Setup Again…**. To change the hotkey, click it and press the new shortcut. It needs ⌃, ⌥ or ⌘ (or is a function key on its own), and ⌘ alone with V, C, X, Z, A, Q or W is refused. Esc cancels, and **Reset to ⌃⌥Space** restores the default. If another app already uses the shortcut, zclack keeps the old one and says so. ⌥ with a character key works, but Settings warns that you can no longer type that character (⌥E starts accents on a US keyboard).
- **Dictation:** **Clean Up Text** and **AI Cleanup (Apple Intelligence)**, both on by default, and **Recognition**: **Parakeet (best accuracy)**, the default, or **Apple only (fastest)**, with no refinement and no AI cleanup. After you release the hotkey, zclack waits at most 0.8 s for AI cleanup still running; anything later keeps the rules' text.
  Under **Advanced**, **Models** lists each model's copies and the one in use. **Import Model…** takes a model folder (for example `~/Library/Application Support/zclack-spike/Models/parakeet-tdt-0.6b-v3`), copies it into zclack's own storage and checks every file against the fingerprints shipped in the app (ADR-016). Only the models zclack ships can be imported. **Use** switches between copies and **Remove** deletes an imported one.
- **Privacy:** **Save history** and **Also save audio**, both off by default, **Show History…** and **Delete All History…**. Turning history off asks whether to keep or delete what was saved.
- **About:** version and build number, **Privacy…** and **Acknowledgements…**.

# For developers

## How it works

- Pass 1 (live): Apple `SpeechAnalyzer` streams gray hypothesis text.
- Pass 2 (revision): Silero VAD closes each utterance, and Parakeet TDT 0.6B v3 (via FluidAudio) re-transcribes it as confirmed text.
- Pass 3 (cleanup): rules remove fillers ("um", "so yeah"), fix spacing and capitals, and turn a spoken "new line" or "new paragraph" into a line break, as each segment arrives, and drop a restart that a pause split across two segments ("I want to. / I want to say thanks.", ADR-013) and a word said again after a pause ("send the the report", ADR-021). Then, if available and on, Apple Intelligence's on-device model removes false starts and restarts, kept only when a guard confirms it changed little and kept every number, name and negation. Never Private Cloud Compute. See ADR-010 in [DECISIONS.md](DECISIONS.md) and [docs/cleanup/2026-11-30-eval.md](docs/cleanup/2026-11-30-eval.md).

The stack was chosen by a measured spike. See [docs/spike/report.md](docs/spike/report.md) and ADR-008 in [DECISIONS.md](DECISIONS.md).

## Repository layout

| Path | What |
|---|---|
| `App/` | macOS menu-bar app (SwiftUI), generated into an Xcode project by XcodeGen |
| `Packages/ZclackCore` | UI-independent pipeline logic and audio I/O |
| `Packages/ZclackEngines` | Engine adapters: Apple Speech, FluidAudio (Parakeet + Silero), Apple Intelligence (on-device text cleanup), WhisperKit (spike only), and the dev-only model downloader `FluidModelDownload` (not linked into the app) |
| `Taskfile.yml` | Shortcuts (`task`) for the scripts below |
| `Tools/install.sh` | Installs, updates and uninstalls zclack |
| `Tools/doctor.sh` | Checks what installing needs, and the installed app |
| `Tools/icon` | Draws the app icon |
| `Tools/models` | Model fingerprints and the script that stages models into the app |
| `Tools/spike` | Evaluation harness used to choose the speech stack and to measure text cleanup |
| `Tools/axprobe` | Text-insertion probe (sandboxed vs not) |
| `Tools/ci` | Tests and checks. `render-screens.sh` draws the app's screens into `build/screens` |
| `docs/` | Design specs, plans, spike report, owner checks |

## Build and run

Requirements are those under [Install](#install); the certificate is optional here. If `swift` on your PATH comes from swiftly or another toolchain, it may shadow Xcode's. Run Swift commands as `xcrun swift …` with `DEVELOPER_DIR` set.

The app bundles the Parakeet and Silero models, so a build needs them on disk once. The fetch is a dev-only step that uses the network; the app itself never does. Set the Xcode to use:

```bash
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
```

Fetch the models, once:

```bash
xcrun swift run --package-path Tools/spike zclack-spike fetch-models
```

Build the Release app. This checks the models against `Tools/models/models.sha256`:

```bash
Tools/ci/build-app.sh
```

Open it. Quit an installed zclack first, or the two copies compete for the hotkey:

```bash
open build/DerivedData.noindex/Build/Products/Release/Zclack.app
```

For Xcode, run `Tools/models/stage-models.sh` once, then `xcodegen generate` and `open Zclack.xcodeproj`.

`build-app.sh` signs ad hoc unless `ZCLACK_SIGN_IDENTITY` names your certificate:

```bash
ZCLACK_SIGN_IDENTITY="zclack Local Signing" Tools/ci/build-app.sh
```

An ad-hoc signature changes on every build, so macOS asks for the permissions again, and you must remove the old zclack entry from Device Control and Data Access with **−** before adding the new build. Builds from Xcode or `xcodebuild test` are always ad-hoc signed. The privacy checks pass with either signature.

## Test and verify

```bash
Tools/ci/run-all.sh
```

To run only the app tests (they build into `build/TestDerivedData.noindex`, away from the Release build):

```bash
xcodegen generate --quiet && xcodebuild -project Zclack.xcodeproj -scheme Zclack -destination 'platform=macOS' -derivedDataPath build/TestDerivedData.noindex test
```

`run-all.sh` builds the Release app once, then runs:

- **Package and app tests.** One app test confirms FluidAudio's offline mode is on after a real app launch.
- **Privacy checks** (`Tools/ci/check-privacy.sh`) on the Release app: the code signature is valid; the entitlements are exactly App Sandbox, audio input and user-selected read-only file access (for model import, ADR-016), each on (any other key, including any network entitlement, read-write file access or bookmarks, fails); hardened runtime is on; the bundle contains no code besides the main executable (named by `CFBundleExecutable`, every architecture checked), which links only system libraries; the app depends on exactly five package products (`ZclackCore`, `ZclackAudio`, `AppleSpeechEngine`, `FluidAudioEngine` and `AppleIntelligenceEngine`), and its Release link inputs contain no WhisperKit or dev-downloader code; no source (app, packages, spike) names Private Cloud Compute and the executable references it neither as a symbol nor as a string, every architecture (Apple Intelligence stays on this Mac; the check fails if a tool fails); the launch code calls `AppBootstrap.run()`, which calls `FluidOffline.enforce()`; the bundled model files are exactly those in `Tools/models/models.sha256`, each with its recorded SHA-256 (no extra files, symlinks or executable files); and the import manifest in the app (`models.sha256`, `models.json`) is byte for byte `Tools/models`.
- **License check** (`Tools/ci/check-licenses.sh`): every remote package in the committed `Package.resolved` files and in the app's own package resolution has a row in `THIRD_PARTY_LICENSES.md` with the same source URL, and every importable model in `Tools/models/models.json` has a row naming its license. Binary targets fetched by URL and vendored sources are not visible to it; they are covered by hand in the register.
- **Check self-test** (`Tools/ci/test-checks.sh`): plants one violation per check in a copy of the app or its inputs and confirms the check fails with the expected message.
- **Installer tests** (`Tools/ci/test-install.sh`): run `Tools/install.sh`, `Tools/doctor.sh` and the tasks against temporary folders with a fake app. They never touch `/Applications` or a running zclack.

## Licensing

zclack only uses dependencies and models under permissive licenses, plus owner-approved exceptions recorded in `DECISIONS.md` (CC-BY-4.0 for the Parakeet weights). See `THIRD_PARTY_LICENSES.md`.
