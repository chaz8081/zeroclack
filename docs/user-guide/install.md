# Install, update and uninstall zclack

You build zclack from this source code with one command. This guide covers what you need, the installation, and how to update or remove zclack later. For everything after that, see [Using zclack](usage.md).

- [What you need](#what-you-need)
- [Install](#install)
- [All tasks](#all-tasks)
- [What the install script does](#what-the-install-script-does)
- [Update](#update)
- [Uninstall](#uninstall)
- [Signing certificate](#signing-certificate)

## What you need

- a Mac with Apple Silicon and macOS 26 or later;
- Xcode 27.2 or later, in `/Applications/Xcode.app`, opened once after installing it;
- XcodeGen;
- permission to write to `/Applications`: an administrator account is enough, and nothing here uses `sudo`;
- a signing certificate named `zclack Local Signing` (see [Signing certificate](#signing-certificate); you create it once).

zclack is built for macOS 26 or later, and has so far been run on macOS 27 only.

## Install

The commands below use [Task](https://taskfile.dev), a small command runner, and [Homebrew](https://brew.sh). Install Task once:

```bash
brew install go-task
```

If you don't have the source code yet, get it with `git clone https://github.com/chaz8081/zeroclack.git`, which puts it in a new folder, `zeroclack`.

Then, in the folder that holds this source code, install XcodeGen if it is missing, and see what is left to do by hand (Xcode and the certificate):

```bash
task setup
```

When nothing is marked `FIX`, install zclack:

```bash
task install
```

Without Task, run `brew install xcodegen` and then `Tools/install.sh`.

On a first install, zclack then guides you through [setup](usage.md#first-run).

## All tasks

`task` on its own lists every task:

| Task | Does | Without Task |
|---|---|---|
| `task setup` | Installs XcodeGen, then checks what installing needs | `Tools/doctor.sh --prerequisites` (checks only) |
| `task install` | Builds, checks and installs zclack | `Tools/install.sh` |
| `task update` | Pulls newer source code if the branch has a remote, then installs it if it differs | `git pull`, `Tools/install.sh` |
| `task uninstall` | Removes zclack | `Tools/install.sh --uninstall` |
| `task version` | Compares the installed version with this source code | `Tools/install.sh --version` |
| `task doctor` | Checks the tools, certificate, speech models and installed app; changes nothing | `Tools/doctor.sh` |
| `task test` | Runs every test and check, in one to two minutes once everything has been built | `Tools/ci/run-all.sh` |

## What the install script does

`Tools/install.sh` does this, in order:

1. Checks the list under [What you need](#what-you-need). If something is missing, it lists everything to fix and changes nothing. An older Xcode is only a note.
2. If the speech models are not on this Mac yet, tells you they are about 470 MB from huggingface.co, and asks `Download them now? [y/N]`. Anything but yes stops the script. The models are saved in `~/Library/Application Support/zclack-spike/Models`.
3. Builds zclack and signs it. This takes a few minutes the first time. The first build also fetches the source of the libraries zclack uses from GitHub. macOS may ask for your keychain password so that the build can use the certificate.
4. Runs the privacy checks on the app it is about to install. If they fail, nothing is installed.
5. If zclack is running, from any folder, says so and waits: `Finish any dictation, then press Return to quit zclack and install.` If you quit zclack yourself instead, the script carries on. Ctrl-C (or typing anything before Return) stops, and nothing changes. Without a terminal to press Return in, the script stops too.
6. Puts the new app at `/Applications/Zclack.app`, replacing the one there. If the replacement fails, the old app stays.
7. Removes the copy left in the build folder and opens the installed app.

## Update

```bash
task update
```

Settings, history and imported models are kept. macOS should keep the permissions too, because the app's identifier and certificate stay the same.

The menu's **About zclack** item shows the version and build number you have. Settings → About adds how old its source code is, because zclack never looks for updates, and **What's New…** there opens the [changelog](../../CHANGELOG.md) in your browser. To compare your copy with the source code in this folder:

```bash
task version
```

It changes nothing. The build number counts git commits, so changes that are not committed yet don't show.

## Uninstall

If you turned on **Open at Login**, turn it off first: the script can't. If you forget, remove zclack under System Settings → General → Login Items. Then run:

```bash
task uninstall
```

If zclack is running, it waits for Return before quitting it, as the install does. It removes `/Applications/Zclack.app`. It then asks whether to delete your settings, history, draft and imported models permanently (`~/Library/Containers/dev.zclack.app`). The default is No, which keeps them. If macOS refuses to delete that folder, the script tells you how to move it to the Trash in Finder.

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
