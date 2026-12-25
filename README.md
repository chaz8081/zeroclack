<h1 align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/logo-dark.svg">
    <img src="docs/assets/logo-light.svg" alt="zclack" width="360">
  </picture>
</h1>

<p align="center">
  <strong>Dictation that stays on your Mac.</strong><br>
  Hold the hotkey, speak, let go. Your words land in the app you were typing in.
</p>

<p align="center">
  <a href="docs/user-guide/install.md#what-you-need"><img src="docs/assets/badges/platform.svg" alt="Requires macOS 26 or later on Apple Silicon"></a>
  <a href="project.yml"><img src="docs/assets/badges/swift.svg" alt="Swift 6"></a>
  <a href="App/Zclack.entitlements"><img src="docs/assets/badges/network.svg" alt="Network entitlement: none"></a>
  <a href="PRIVACY.md#what-zclack-promises"><img src="docs/assets/badges/telemetry.svg" alt="Telemetry: none"></a>
  <a href="LICENSE"><img src="docs/assets/badges/license.svg" alt="License: Apache 2.0"></a>
  <a href="#status"><img src="docs/assets/badges/status.svg" alt="Status: early development"></a>
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/screens/panel-speaking-dark.png">
    <img src="docs/assets/screens/panel-speaking-light.png" alt="The zclack panel during a dictation. Confirmed words read “Let's move the review to Thursday,” and gray words that may still change read “and send the notes to”. Below them are a level meter, the hint “Release to paste” and a stop button." width="528">
  </picture><br>
  <sub>The panel while you speak. Gray words may still change.</sub>
</p>

zclack ("zero clack") is a native menu-bar app for macOS. Hold ⌃⌥Space and talk: words appear in a small panel as you say them, a second speech model refines them, and letting go pastes the text where you were typing. All of it runs on your Mac. zclack has no servers, no accounts and no access to the network.

## Privacy you can check

You don't have to take these on trust. Each one can be tested on your own Mac.

| What zclack does | How to check it |
|---|---|
| **Stays offline.** It runs in Apple's App Sandbox without the network entitlement, so macOS blocks every connection zclack itself makes. | `codesign -d --entitlements - /Applications/Zclack.app` lists the sandbox, the microphone, and read-only access to a folder you choose. Nothing else. |
| **Keeps AI cleanup on your Mac.** It uses Apple Intelligence's on-device model, never Private Cloud Compute. | [`check-privacy.sh`](Tools/ci/check-privacy.sh) fails if the source code or the app refers to Private Cloud Compute. |
| **Saves no audio or text unless you ask.** History, saving audio with it, and a draft while you speak are separate switches, all off by default. | The [history folder](PRIVACY.md#history-off-by-default) and the [draft folder](PRIVACY.md#a-draft-while-you-speak-off-by-default) do not exist until you turn them on. |
| **Hears its hotkey, not your typing.** macOS tells zclack only when that shortcut is pressed and released. Settings reads other keys only while you record a new shortcut. A trial setting, off by default, also asks macOS how many keys and clicks there were, never which. | [`verify-app.sh`](Tools/verify-app.sh) fails if the app imports or names any of the known APIs for watching keys or reading other apps, and `check-privacy.sh` also searches the source code for them. |
| **Knows its models.** Parakeet and Silero ship inside the app. An imported copy is used only if every file matches. | [`models.sha256`](Tools/models/models.sha256) lists the fingerprint of every file, and `check-privacy.sh` compares the app with it. |

The installer runs the privacy checks on the app it has just built, and installs nothing if one fails. Two things do use the network, and neither is the app itself: building zclack fetches libraries and speech models, and macOS downloads Apple's speech model once, after you agree. [A diagram](docs/architecture.md#what-stays-on-the-mac) shows what stays on the Mac, and [PRIVACY.md](PRIVACY.md) has the full account.

## How it works

1. **Live.** Apple's on-device speech recognizer shows words while you are still talking.
2. **Refined.** When you pause or let go, a second on-device model, Parakeet, hears that stretch of speech again as a whole, and its text replaces the live words.
3. **Cleaned up.** Rules remove fillers such as "um" and fix spacing and capitals. Apple Intelligence, if it is available and switched on, then removes false starts. Its result is used only if it changes little and keeps your numbers, names and negations.

The text is pasted once, at the end, and zclack then puts back what was on your clipboard, unless that was a copied password. It never pastes into a password field.

The speech models were chosen by [comparing four combinations](docs/spike/report.md) on 25 recordings of one speaker and 50 clips of the public LibriSpeech set. The architecture page follows the path [from speech to text](docs/architecture.md#from-speech-to-text) in more detail.

## Get started

zclack is built from this source code. You need a Mac with Apple Silicon, macOS 26 or later, Xcode 27.2 or later, [Homebrew](https://brew.sh), and a [signing certificate](docs/user-guide/install.md#signing-certificate) that you create once. zclack is built for macOS 26 or later, and has so far been run on macOS 27 only.

Get the source code and [Task](https://taskfile.dev), a small command runner. `task setup` then installs XcodeGen if it is missing, and marks what is left to do by hand with `FIX`:

```bash
git clone https://github.com/chaz8081/zeroclack.git
cd zeroclack
brew install go-task
task setup
```

When nothing is marked `FIX`, build, check and install zclack:

```bash
task install
```

The installer asks before it downloads the speech models (about 470 MB). zclack then opens and walks you through setup, which ends with your first dictation.

The [installation guide](docs/user-guide/install.md) explains every step, how to install without Task, and how to update or uninstall.

## Documentation

- **Using zclack:** [install, update and uninstall](docs/user-guide/install.md) · [setup, dictating, the menu and settings](docs/user-guide/usage.md)
- **Privacy:** [what zclack promises, stores and asks permission for](PRIVACY.md)
- **Security:** [how to report a vulnerability](SECURITY.md)
- **What changed:** [changelog](CHANGELOG.md)
- **Contributing:** [how to report a problem or propose a change](CONTRIBUTING.md)
- **How it is built:** [architecture](docs/architecture.md) · [development](docs/development.md) (build, run and test) · [decisions](DECISIONS.md)
- **Everything else:** [documentation index](docs/README.md)

## Status

zclack is in early development and made for personal use. Dictation, text cleanup, optional history and model import work today. It recognizes US English. There is no ready-made download and no automatic update: you build and update it from source.

## Licensing

zclack's own code is under the [Apache License 2.0](LICENSE). The license does not cover the use of the zclack name and logo as trademarks.

zclack only uses dependencies and models under permissive licenses, plus owner-approved exceptions recorded in [DECISIONS.md](DECISIONS.md) (CC-BY-4.0 for the Parakeet weights). [THIRD_PARTY_LICENSES.md](THIRD_PARTY_LICENSES.md) lists them all, with sources and attribution.
