# Development

How to find your way in the source code, build zclack and check a change. To install zclack for daily use, follow [Install](user-guide/install.md) instead. For the design behind the folders, read [Architecture](architecture.md).

- [Repository layout](#repository-layout)
- [Build and run](#build-and-run)
- [Test and verify](#test-and-verify)
- [On GitHub](#on-github)
- [Measure](#measure)
- [Make a change](#make-a-change)

## Repository layout

| Path | What |
|---|---|
| `App/` | macOS menu-bar app (SwiftUI), generated into an Xcode project by XcodeGen |
| `project.yml` | The app's definition for XcodeGen: contents, entitlements, dependencies |
| `Packages/ZclackCore` | Pipeline logic without any interface (`ZclackCore`), and audio input and files (`ZclackAudio`) |
| `Packages/ZclackEngines` | Engine adapters: Apple Speech, FluidAudio (Parakeet + Silero), Apple Intelligence (on-device text cleanup), WhisperKit (spike only), and the dev-only model downloader `FluidModelDownload` (not linked into the app) |
| `Taskfile.yml` | Shortcuts (`task`) for the scripts below |
| `Tools/install.sh` | Installs, updates and uninstalls zclack |
| `Tools/doctor.sh` | Checks what installing needs, and the installed app |
| `Tools/release.sh` | Prepares a release; publishes nothing ([Release](release.md)) |
| `Tools/verify-app.sh` | Checks a built app on its own, also on a Mac without developer tools |
| `Tools/icon` | Draws the app icon |
| `Tools/models` | Model fingerprints and the script that stages models into the app |
| `Tools/spike` | Evaluation harness used to choose the speech stack and to measure text cleanup |
| `Tools/axprobe` | Text-insertion probe (sandboxed vs not) |
| `.github` | [Checks on GitHub](#on-github) and Dependabot |
| `Tools/ci` | Tests and checks. `render-screens.sh` draws the app's screens into `build/screens` |
| `Tests/fixtures` | Prompts and samples for tests and evaluations. The owner's voice recordings stay out of the repository |
| `docs/` | Documentation: [the index](README.md) says what is where |
| `DECISIONS.md` | [The decisions](../DECISIONS.md) and their reasons |
| `LICENSE`, `NOTICE` | The [license](../LICENSE) of zclack's own code (Apache 2.0), and its copyright notice |
| `PRIVACY.md`, `THIRD_PARTY_LICENSES.md` | [Privacy](../PRIVACY.md) and [licenses](../THIRD_PARTY_LICENSES.md). Both are also shown in the app |
| `SECURITY.md` | [How to report a vulnerability](../SECURITY.md) |

## Build and run

The requirements are those of [Install](user-guide/install.md), except that the [signing certificate](user-guide/install.md#signing-certificate) is optional here.

Set the Xcode to use:

```bash
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
```

If `swift` on your PATH comes from swiftly or another toolchain, it may shadow Xcode's. Run Swift commands as `xcrun swift …` with `DEVELOPER_DIR` set.

The app bundles the Parakeet and Silero models, so a build needs them on disk once. The fetch is a dev-only step that uses the network; the app itself never does. If zclack was installed from this source code before, they are already there. Otherwise fetch them, once:

```bash
xcrun swift run --package-path Tools/spike zclack-spike fetch-models --app-only
```

Without `--app-only`, the command also fetches the Whisper models, which only the evaluation harness uses.

Build the Release app. This checks the models against `Tools/models/models.sha256`:

```bash
Tools/ci/build-app.sh
```

Open it. Quit an installed zclack first, or the two copies compete for the hotkey:

```bash
open build/DerivedData.noindex/Build/Products/Release/Zclack.app
```

### In Xcode

Run `Tools/models/stage-models.sh` once, then:

```bash
xcodegen generate
open Zclack.xcodeproj
```

### Signing

`build-app.sh` signs ad hoc unless `ZCLACK_SIGN_IDENTITY` names your certificate:

```bash
ZCLACK_SIGN_IDENTITY="zclack Local Signing" Tools/ci/build-app.sh
```

An ad-hoc signature changes on every build, so macOS asks for the permissions again, and you must remove the old zclack entry from Device Control and Data Access (System & App Protection Override on macOS 27.3) with **−** before adding the new build. Builds from Xcode or `xcodebuild test` are always ad-hoc signed. The privacy checks pass with either signature.

A Debug build, which is what Xcode and the tests run, has the identifier `dev.zclack.app.debug`. To macOS it is another app, with its own permissions, settings and history. So it can't disturb the zclack in your Applications folder ([ADR-017](../DECISIONS.md#adr-017-local-installer)). A Release build has the real identifier `dev.zclack.app`: quit the installed zclack before you open one from the build folder.

## Test and verify

Run everything (or `task test`). It takes one to two minutes once everything has been built:

```bash
Tools/ci/run-all.sh
```

To run only the app tests (they build into `build/TestDerivedData.noindex`, away from the Release build):

```bash
xcodegen generate --quiet && xcodebuild -project Zclack.xcodeproj -scheme Zclack -destination 'platform=macOS' -derivedDataPath build/TestDerivedData.noindex test
```

`run-all.sh` builds the Release app once, then tests the core on its own, because those tests follow deadlines in real time. On a Mac with fewer than 8 cores, such as GitHub's, it also runs them one at a time. After them it runs `ZclackCoreTimingTests`, alone and one test at a time on every Mac. Then it runs the rest at the same time:

- **Package and app tests.** One app test confirms FluidAudio's offline mode is on after a real app launch.
- **Privacy checks** (`Tools/ci/check-privacy.sh`) on the Release app and its source; see [below](#privacy-checks).
- **License check** (`Tools/ci/check-licenses.sh`). Every remote package in the committed `Package.resolved` files and in the app's own package resolution has a row in `THIRD_PARTY_LICENSES.md` with the same source URL and version, and every importable model in `Tools/models/models.json` has a row naming its license. Binary targets fetched by URL and vendored sources are not visible to it; they are covered by hand in the register.
- **Lint** (`Tools/ci/lint.sh`). The Swift rules in `.swift-format`, script syntax, stray whitespace, conflict markers, and the links between the Markdown files. It needs no build and takes a second. Layout findings are left out: the code is laid out by hand, so don't run the formatter over whole files.
- **Check self-test** (`Tools/ci/test-checks.sh`). It plants one violation per check in a copy of the app or its inputs and confirms the check fails with the expected message.
- **Installer tests** (`Tools/ci/test-install.sh`). They run `Tools/install.sh`, `Tools/doctor.sh` and the tasks against temporary folders with a fake app. They never touch `/Applications` or a running zclack.
- **Release tests** (`Tools/ci/test-release.sh`). They run `Tools/release.sh` in a temporary repository with fakes. Nothing is sent or published.
- **A test of the change filter** (`Tools/ci/test-needs-mac-tests.sh`): which changes need the tests [on GitHub](#on-github).
- **A test of `run-all.sh` itself** (`Tools/ci/test-run-all.sh`), with fakes: a failure in any part must fail the run.

A test whose result depends on how fast or how busy the Mac is, such as one with a time limit, belongs in `Packages/ZclackCore/Tests/ZclackCoreTimingTests`. A test that only waits for something to happen does not. Fakes that both targets need are in `Tests/ZclackCoreTestSupport`. A full `swift test` of the package runs the timing tests together with the others, so a limit can be missed there. To run them as `run-all.sh` does:

```bash
xcrun swift test --no-parallel --package-path Packages/ZclackCore --filter ZclackCoreTimingTests
```

Some tests run only when an environment variable asks for them, so `run-all.sh` skips them on every Mac: most tests of the real engines (`ZCLACK_INTEGRATION=1`), the ones that turn the microphone on (`ZCLACK_MIC_TESTS=1`) and one that measures memory (`ZCLACK_MEMORY_TEST=1`). The test files say what each needs.

`Tests/draft-kill/run.sh` is not part of `run-all.sh`. Run it after a change to how the draft file is written (ADR-029): it kills a writing process with SIGKILL 500 times and checks that the draft is always whole, and runs a control that writes in place and must fail.

`Tests/upgrade-kill/run.sh` is not part of it either. Run it after a change to how the history database is updated (ADR-030): it kills the update with SIGKILL at each step and at random moments, and starts two processes together 150 times; every run must end with every entry, text and recording.

### Privacy checks

`check-privacy.sh` fails unless everything in the list below is true. It runs `Tools/verify-app.sh` for the checks of the app itself (signature, entitlements, code in the app, Private Cloud Compute, key watching in the app, bundled models) and adds those that need the source code or the build. `verify-app.sh` is one file that someone can download and run without Xcode, so it uses only tools that macOS itself has.

- **Signature:** the code signature is valid and hardened runtime is on.
- **Entitlements:** they are exactly App Sandbox, audio input and user-selected read-only file access (for model import, ADR-016), each on. Any other key fails, including any network entitlement, read-write file access or bookmarks.
- **Code in the app:** the bundle contains no code besides the main executable (named by `CFBundleExecutable`, every architecture checked), which links only system libraries.
- **Dependencies:** the app depends on exactly five package products (`ZclackCore`, `ZclackAudio`, `AppleSpeechEngine`, `FluidAudioEngine` and `AppleIntelligenceEngine`), and its Release link inputs contain no WhisperKit or dev-downloader code.
- **Apple Intelligence stays on this Mac:** no source (app, packages, spike) names Private Cloud Compute, and the executable references it neither as a symbol nor as a string, in any architecture. The check fails if a tool fails.
- **Offline library:** the launch code calls `AppBootstrap.run()`, which calls `FluidOffline.enforce()`.
- **Bundled models:** the files are exactly those in `Tools/models/models.sha256`, each with its recorded SHA-256 (no extra files, symlinks or executable files).
- **Import manifest:** the one in the app (`models.sha256`, `models.json`) is byte for byte `Tools/models`.
- **Clipboard:** every clipboard write in the source goes through the one function that keeps it on this Mac.
- **History:** every history database in the source is set up with iCloud sync off.
- **Logging:** in the app's source and the linked package sources, only `App/Sources/Diagnostics/ErrorLog.swift` calls a logging function. It takes a fixed place and an error, never text, and [PRIVACY.md](../PRIVACY.md) lists what it writes, so change both together.
- **Typing:** the app's source and the linked package sources use no API that can watch keys or read other apps, and the executable imports and names none, in any architecture. The allowed ones, with reasons, are listed in both scripts. `addLocalMonitorForEvents` is allowed only in the shortcut recorder.

To add a rule, put the check where its input is: in `verify-app.sh` if the app alone shows it, otherwise in `check-privacy.sh` (a source rule about an API is one row in `RULES`). Print `PASS` or `FAIL` lines and set the failure flag. Then plant a violation in `test-checks.sh`. `expect_each` runs a check once for several violations and needs a `FAIL` line for each.

## On GitHub

| Workflow | Runs | When |
|---|---|---|
| Lint (`.github/workflows/lint.yml`) | `Tools/ci/lint.sh` on Linux | Every pull request and every push to `main` |
| Tests (`.github/workflows/tests.yml`) | `Tools/ci/run-all.sh` on macOS | The same, unless only documents changed. `PRIVACY.md` and `THIRD_PARTY_LICENSES.md` are part of the app, so they do count |

The Tests workflow starts for every change. A small job on Linux, `Tools/ci/needs-mac-tests.sh`, decides whether the Mac is needed. If only documents changed, the Mac job is skipped, and GitHub counts a skipped job as passed. When it cannot tell, for example after a force push, the tests run. So `main` can require both checks, by the names of their jobs: **Swift rules, scripts, links** and **Build, tests, privacy and license checks**. Renaming a job means changing the ruleset too.

Both can also be started by hand on the repository's **Actions** page. GitHub's standard runners cost nothing for a public repository, but the Mac is small and slow, and there can be a queue for it. So run `run-all.sh` locally first, and don't use GitHub to find out whether something works. GitHub's Mac builds with Xcode 27.2, the oldest version zclack supports; yours may be newer. The test that needs Apple Intelligence is skipped there, as it is on any Mac without it.

### A run that never started

Sometimes no Mac picks up the job. The run ends red although nothing was tested, and nothing is wrong with the code. You can tell by two things: the job has no steps, and `gh run view <id>` shows this annotation:

> The job was not acquired by Runner of type hosted even after multiple attempts

Start the run again, with the **Re-run jobs** button on its page or with:

```bash
gh run rerun <id>
```

`gh run list --workflow tests.yml` shows the ids. Nothing restarts it by itself ([ADR-031](../DECISIONS.md#adr-031-a-red-result-means-a-fault)). A red run that has steps is a real result: read its log.

Dependabot (`.github/dependabot.yml`) looks for new versions of the libraries and of the workflows' actions once a month and opens a pull request. Nothing is merged by itself. A pull request for a library fails the license check on purpose; see [Make a change](#make-a-change).

## Measure

`Tools/spike` holds `zclack-spike`, the evaluation harness. It replays recordings through the same core and adapters as the app and reports accuracy, latency and punctuation. This lists its commands:

```bash
xcrun swift run --package-path Tools/spike zclack-spike --help
```

Commands that replay speech need recordings. The owner's are not in the repository; `Tools/spike/scripts/fetch-librispeech.sh` downloads a public test set. `report` rewrites the results table in [the spike report](spike/report.md) from `docs/spike/results`. Put a new evaluation in `docs/records/evaluations`.

Recordings are not in git, so a second worktree has none. `ZCLACK_FIXTURES=/path/to/checkout/Tests/fixtures` reads them where they are.

`voices` prints what the app would paste for each recorded voice. With `--snr` other LibriSpeech readers talk in the background, that many decibels below the speech ([evaluation](records/evaluations/2026-12-24-voices-and-noise.md)):

```bash
xcrun swift run -c release --package-path Tools/spike zclack-spike voices --set librispeech --set dictation --snr 20 --snr 10 --snr 5
```

To record another person with the same prompts, follow [Record another voice](verification/record-another-voice.md). The harness's own tests, for the mixing and the scores:

```bash
xcrun swift test --package-path Tools/spike
```

## Make a change

- **A license or privacy trade-off** needs an entry in [DECISIONS.md](../DECISIONS.md) and the owner's approval.
- **A new dependency** needs a row in [THIRD_PARTY_LICENSES.md](../THIRD_PARTY_LICENSES.md); the license check fails without one.
- **A new version of a dependency** (also from Dependabot) fails the license check until its row names that version. Look at the license of the new version and at its release notes first, for FluidAudio also at anything that touches the network (ADR-007). Then update the row and run `Tools/ci/run-all.sh`.
- **A new version of FluidAudio** also needs a test with long speech, before and after the update, because `run-all.sh` does not measure accuracy. This plays the LibriSpeech clips (see [Measure](#measure)) five in a row, without pauses, and takes about a minute once it is built:

  ```bash
  xcrun swift run -c release --package-path Tools/spike zclack-spike pauses --set librispeech --rules-only --chain 5 --pause 0
  ```

  The line that starts with `==` gives the word error rate (WER), which must not rise. It is 3.09% today. When 0.18.7 came it was 3.28%, and with 0.18.5 it was 5.98%, because words were lost in speech longer than 15 s; the same clips one at a time showed nothing ([evaluation](records/evaluations/2026-12-23-fluidaudio-0.18.7.md)). `zclack-spike endings` lists dictations that end with a word nobody said ([evaluation](records/evaluations/2026-12-24-invented-and-lost-words.md)). With `--order 1`, `--order 2` and so on the clips play in another order: a skipped phrase can show in one order only ([evaluation](records/evaluations/2026-12-24-skipped-phrases.md)).
- **A new importable model** needs its fingerprints, an entry in `Tools/models/models.json`, a license row and the owner's approval: see "Adding a model later" in [ADR-016](../DECISIONS.md#adr-016-verified-model-import).
- **Another entitlement, or another package product in the app,** fails the privacy checks until the allowed list in `check-privacy.sh` changes with it.
- **What zclack stores, sends or asks permission for** is described in [PRIVACY.md](../PRIVACY.md). Change both together.
