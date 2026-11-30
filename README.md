# zclack (zero clack)

Private, offline live dictation for macOS. Words appear instantly as you speak, are refined in place by a stronger on-device model, and are pasted into the app you're typing in. No audio or text ever leaves your Mac. See [PRIVACY.md](PRIVACY.md).

Status: early development. The app shell exists; dictation, the hotkey, and the transcript panel are next.

## How it works

- Pass 1 (live): Apple `SpeechAnalyzer` streams gray hypothesis text.
- Pass 2 (revision): Silero VAD closes each utterance, and Parakeet TDT 0.6B v3 (via FluidAudio) re-transcribes it as confirmed text.
- Pass 3 (cleanup): punctuation, casing and filler removal (planned).

The stack was chosen by a measured spike. See [docs/spike/report.md](docs/spike/report.md) and ADR-008 in [DECISIONS.md](DECISIONS.md).

## Repository layout

| Path | What |
|---|---|
| `App/` | macOS menu-bar app (SwiftUI), generated into an Xcode project by XcodeGen |
| `Packages/ZclackCore` | UI-independent pipeline logic and audio I/O |
| `Packages/ZclackEngines` | Engine adapters: Apple Speech, FluidAudio (Parakeet + Silero), WhisperKit (spike only) |
| `Tools/spike` | Evaluation harness used to choose the speech stack |
| `Tools/axprobe` | Text-insertion probe (sandboxed vs not) |
| `Tools/ci` | Privacy and license checks |
| `docs/` | Design spec, plans, spike report |

## Requirements

- Apple Silicon Mac, macOS 26 or later
- Xcode 27.2 or later (selected per command with `DEVELOPER_DIR`; see below)
- XcodeGen: `brew install xcodegen`

If `swift` on your PATH comes from swiftly or another toolchain, it may shadow Xcode's. Run Swift commands as `xcrun swift …` with `DEVELOPER_DIR` set.

## Build and run

```bash
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
xcodegen generate
open Zclack.xcodeproj
```

Or from the command line: `Tools/ci/build-app.sh`, then `open build/DerivedData/Build/Products/Release/Zclack.app`.

## Test and verify

```bash
Tools/ci/run-all.sh
```

This runs the package tests, the app tests, the privacy checks (sandbox on, no network entitlement, only system libraries linked, FluidAudio forced offline, spike-only code not shipped) and the license check (every resolved package listed in `THIRD_PARTY_LICENSES.md`).

## Licensing

zclack only uses dependencies and models under permissive licenses, plus owner-approved exceptions recorded in `DECISIONS.md` (CC-BY-4.0 for the Parakeet weights). See `THIRD_PARTY_LICENSES.md`.
