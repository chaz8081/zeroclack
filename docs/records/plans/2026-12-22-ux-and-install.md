# UX Polish and Simple Install Implementation Plan

> **Record, not instructions.** Plan of 2026-12-22, carried out as [ADR-017](../../../DECISIONS.md#adr-017-local-installer) and [ADR-018](../../../DECISIONS.md#adr-018-ux). For zclack as it is now, read [the architecture](../../architecture.md).

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** zclack installs and updates with one command, guides a new user to a first dictation, and is quiet and clear in daily use.

**Architecture:** An install script wraps the existing build and privacy checks. In the app, the decisions (which panel, which setup step, which menu line) move out of `AppModel` into small pure value types tested without windows; SwiftUI views only draw them. No engine, cleanup or insertion behavior changes.

**Tech Stack:** Swift 6, SwiftUI, AppKit, ServiceManagement (`SMAppService`), Swift Testing, XcodeGen, bash.

**Spec:** `docs/records/specs/2026-12-22-ux-and-install.md`

---

## Rules for every task

- Work on branch `polish/ux`. Commit after each task. Never push.
- `export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`, and always `xcrun swift …`, never bare `swift`.
- **Never set `ZCLACK_SIGN_IDENTITY` to the owner's certificate, and never run `Tools/install.sh` for real.** Signing can hang on a keychain prompt, and the install replaces the owner's app. Only `Tools/ci/test-install.sh` runs the script.
- Never use `osascript` or System Events. Never quit or launch the owner's running zclack.
- No new dependency, entitlement or network access.
- App tests after a change to `App/`:

```bash
xcodegen generate --quiet && xcodebuild -project Zclack.xcodeproj -scheme Zclack -destination 'platform=macOS' -derivedDataPath build/TestDerivedData test 2>&1 | grep -E 'Test run with|: error:|✘|\*\* TEST'
```

  Expected: `** TEST SUCCEEDED **`. Core tests: `xcrun swift test --package-path Packages/ZclackCore`.

**What was already run while planning:** the icon script, `install.sh` and `test-install.sh` (all cases pass), and `AudioLevel`, `PanelContent`, `SetupFlow`, `MenuStatus`, `LoginItem` and `LevelMeter` with their test suites (29 tests pass in a scratch package, with a stand-in for `AppModel.PanelState`). The other Swift blocks, including every change to `AppModel` and the views, have not been compiled. If the compiler disagrees with one, fix it and keep the behavior the tests describe.

## File map

| File | Change |
|---|---|
| `Tools/icon/make-icon.swift`, `App/Assets.xcassets/` | New: the icon and its source |
| `Tools/install.sh`, `Tools/ci/test-install.sh` | New: installer and its tests |
| `Packages/ZclackCore/Sources/ZclackCore/AudioLevel.swift` | New: loudness of a chunk |
| `App/Sources/Panel/PanelContent.swift`, `LevelMeter.swift` | New: what the panel shows; the meter |
| `App/Sources/Panel/TranscriptView.swift`, `PanelController.swift` | Redrawn panel; keeps its center as it changes width |
| `App/Sources/Setup/SetupFlow.swift` | New: which setup step |
| `App/Sources/Setup/SetupView.swift` | Rewritten as guided steps |
| `App/Sources/Setup/SetupWindowController.swift` | Split out of `SetupView.swift` |
| `App/Sources/MenuStatus.swift`, `MenuContent.swift` | Status logic; shorter menu |
| `App/Sources/Settings/LoginItem.swift` | New: Open at Login |
| `App/Sources/Settings/{General,Dictation,Privacy,About}Settings.swift`, `SettingsNote.swift` | One tab each, split out of `SettingsView.swift` |
| `App/Sources/Dictation/AppModel.swift` | Uses the new types; loses its wording |
| `App/Tests/…` | One test file per new type, plus `RenderTests.swift` |

---

### Task 1: App icon and version

**Files:**
- Create: `Tools/icon/make-icon.swift`, `App/Assets.xcassets/Contents.json`, `App/Assets.xcassets/AppIcon.appiconset/` (generated)
- Modify: `project.yml`, `Tools/ci/build-app.sh`

- [ ] **Step 1: Write the icon script** to `Tools/icon/make-icon.swift`:

```swift
// Draws zclack's app icon, a keycap with a sound wave on it, and writes every macOS size.
// Usage: xcrun swift Tools/icon/make-icon.swift App/Assets.xcassets/AppIcon.appiconset
import AppKit

func color(_ hex: Int) -> CGColor {
    CGColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
}

func rounded(_ rect: CGRect, _ radius: CGFloat) -> CGPath {
    CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
}

/// Drawn on a 1024-unit canvas, origin at the bottom left. The body is Apple's macOS icon
/// shape: 824 units wide, centered, with a 185-unit corner radius.
func draw(in context: CGContext, pixels: Int) {
    context.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)
    let body = CGRect(x: 100, y: 100, width: 824, height: 824)
    context.saveGState()
    context.addPath(rounded(body, 185))
    context.clip()
    let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                              colors: [color(0x5B4FC9), color(0x2F2873)] as CFArray, locations: [0, 1])!
    context.drawLinearGradient(gradient, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])
    context.restoreGState()

    // The key: a darker skirt, and a pale face set slightly higher on it. At 16 pixels there is
    // room for the face only. The small sizes' edges sit on whole pixels, so they stay sharp.
    let tiny = pixels <= 16
    if !tiny {
        context.setFillColor(color(0xB9B4EE))
        context.addPath(rounded(CGRect(x: 232, y: 208, width: 560, height: 584), 118))
        context.fillPath()
    }
    context.setFillColor(color(0xF6F5FF))
    context.addPath(rounded(tiny ? CGRect(x: 192, y: 192, width: 640, height: 640)
                                 : CGRect(x: 262, y: 268, width: 500, height: 500), 96))
    context.fillPath()

    // Small sizes get three bars: five would blur together.
    let small = pixels <= 32
    let heights: [CGFloat] = tiny ? [256, 384, 256] : small ? [192, 320, 192] : [110, 220, 340, 200, 110]
    let width: CGFloat = tiny ? 128 : small ? 64 : 44
    let gap: CGFloat = small ? 64 : 34
    let middle: CGFloat = small ? 512 : 518
    let total = CGFloat(heights.count) * width + CGFloat(heights.count - 1) * gap
    context.setFillColor(color(0x4A3FB0))
    for (index, height) in heights.enumerated() {
        let x = 512 - total / 2 + CGFloat(index) * (width + gap)
        let radius = tiny ? 0 : width / 2
        context.addPath(rounded(CGRect(x: x, y: middle - height / 2, width: width, height: height), radius))
    }
    context.fillPath()
}

guard CommandLine.arguments.count == 2 else {
    FileHandle.standardError.write(Data("usage: make-icon.swift <AppIcon.appiconset>\n".utf8))
    exit(1)
}
let folder = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
var images: [[String: String]] = []
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = points * scale
        let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        draw(in: context, pixels: pixels)
        let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
        let png = NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!
        try png.write(to: folder.appending(path: name))
        images.append(["filename": name, "idiom": "mac", "scale": "\(scale)x", "size": "\(points)x\(points)"])
    }
}
let contents: [String: Any] = ["images": images, "info": ["author": "xcode", "version": 1]]
try JSONSerialization.data(withJSONObject: contents, options: [.prettyPrinted, .sortedKeys])
    .write(to: folder.appending(path: "Contents.json"))
print("wrote \(images.count) images to \(folder.path)")
```

- [ ] **Step 2: Generate the icon**

```bash
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
mkdir -p App/Assets.xcassets
printf '{\n  "info" : { "author" : "xcode", "version" : 1 }\n}\n' > App/Assets.xcassets/Contents.json
xcrun swift Tools/icon/make-icon.swift App/Assets.xcassets/AppIcon.appiconset
```

Expected: `wrote 10 images to …/AppIcon.appiconset`. Open `icon_512x512.png` and `icon_16x16.png`: an indigo tile with a pale key and a sound wave; three clear bars at 16 pixels.

- [ ] **Step 3: Use it.** In `project.yml`, target `Zclack`: add `- path: App/Assets.xcassets` as the second entry of `sources`, add `ASSETCATALOG_COMPILER_APPICON_NAME: AppIcon` to `settings.base`, and change `MARKETING_VERSION` to `0.2.0`.

- [ ] **Step 4: Number builds.** In `Tools/ci/build-app.sh`, before the `if ! xcodebuild` line add:

```bash
# About shows which build is installed: the number of commits it was built from.
BUILD_NUMBER="$(git -C "$ROOT" rev-list --count HEAD)"
```

and add `CURRENT_PROJECT_VERSION="$BUILD_NUMBER"` right after `build` in the `xcodebuild` command.

- [ ] **Step 5: Build and check**

```bash
APP="$(Tools/ci/build-app.sh)"
/usr/libexec/PlistBuddy -c "Print :CFBundleIconName" -c "Print :CFBundleShortVersionString" -c "Print :CFBundleVersion" "$APP/Contents/Info.plist"
Tools/ci/check-privacy.sh "$APP"
```

Expected: `AppIcon`, `0.2.0`, the current commit count, then only `PASS` lines.

- [ ] **Step 6: Commit**

```bash
git add Tools/icon App/Assets.xcassets project.yml Tools/ci/build-app.sh
git commit -m "feat(app): app icon, version 0.2.0 and commit-count build numbers"
```

---

### Task 2: Installer

> **Done, and changed in review.** The scripts in the repository are the current ones. The code below is the first version, kept for the record: don't copy it again.

**Files:**
- Create: `Tools/ci/test-install.sh`, `Tools/install.sh`
- Modify: `Tools/ci/run-all.sh`

- [ ] **Step 1: Write the test** to `Tools/ci/test-install.sh` and `chmod +x` it:

```bash
#!/usr/bin/env bash
# Tests Tools/install.sh against temporary folders and a tiny fake app. Never touches
# /Applications, the real container or a running zclack.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
INSTALL="${ZCLACK_INSTALL_SCRIPT:-$ROOT/Tools/install.sh}"
WORK="$(mktemp -d /tmp/zclack-install.XXXXXX)"
FAKE_PID=""
finish() { [[ -z "$FAKE_PID" ]] || kill -KILL "$FAKE_PID" 2>/dev/null || true; rm -rf "$WORK"; }
trap finish EXIT
FAIL=0
pass() { echo "PASS  $1"; }
fail() { echo "FAIL  $1"; sed 's/^/      /' "$WORK/out"; FAIL=1; }
check() { local name="$1"; shift; if "$@"; then pass "$name"; else fail "$name"; fi; }

# At most 15 characters: pgrep -x compares the kernel's short process name.
NAME="zclackfake$((RANDOM % 9999))"
printf '#include <signal.h>\n#include <unistd.h>\nint main(int c, char **v) { if (c > 1) signal(SIGTERM, SIG_IGN); sleep(60); return 0; }\n' >"$WORK/fake.c"
xcrun clang -o "$WORK/$NAME" "$WORK/fake.c"

# The fake build: signs an app whose version is $WORK/version and prints its path.
cat >"$WORK/build" <<SH
#!/usr/bin/env bash
set -euo pipefail
APP="$WORK/built/Zclack.app"
rm -rf "\$APP"; mkdir -p "\$APP/Contents/MacOS"
cp "$WORK/$NAME" "\$APP/Contents/MacOS/Zclack"
/usr/libexec/PlistBuddy -c "Add :CFBundleExecutable string Zclack" -c "Add :CFBundleIdentifier string dev.zclack.installtest" \
  -c "Add :CFBundleShortVersionString string \$(cat "$WORK/version")" -c "Add :CFBundleVersion string 1" "\$APP/Contents/Info.plist" >/dev/null
codesign --force --sign - "\$APP" 2>/dev/null
echo "\$APP"
SH
# An mv that fails when moving the new app into place.
cat >"$WORK/badmv" <<'SH'
#!/usr/bin/env bash
[[ "$1" == *.new ]] && exit 1
exec mv "$@"
SH
chmod +x "$WORK/build" "$WORK/badmv"
mkdir -p "$WORK/Applications" "$WORK/models/Models/parakeet-tdt-0.6b-v3" "$WORK/models/Models/silero-vad"

# run <answer> <args...>: runs the installer in the sandbox folders.
run() {
  local answer="$1"; shift
  echo "$answer" | env ZCLACK_INSTALL_DIR="$WORK/Applications" ZCLACK_CONTAINER="$WORK/container" \
    ZCLACK_BUILD_COMMAND="$WORK/build" ZCLACK_CHECK_COMMAND="${CHECK_WITH:-true}" ZCLACK_OPEN_COMMAND=true \
    ZCLACK_MV="${MV_WITH:-mv}" ZCLACK_PROCESS_NAME="$NAME" ZCLACK_QUIT_TIMEOUT=1 ZCLACK_SIGN_IDENTITY=- \
    ZCLACK_MODELS="$WORK/models" "$INSTALL" "$@" >"$WORK/out" 2>&1
}
installed() { /usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$WORK/Applications/Zclack.app/Contents/Info.plist"; }
is_version() { [[ "$(installed)" == "$1" ]]; }
no_leftovers() { [[ ! -e "$WORK/Applications/.Zclack.app.new" && ! -e "$WORK/Applications/.Zclack.app.old" ]]; }
fails() { ! run "$@"; }

echo 1.0 >"$WORK/version"
check "fresh install succeeds" run n
check "fresh install puts the app in place" is_version 1.0
check "the build copy is removed" test ! -e "$WORK/built/Zclack.app"

mkdir -p "$WORK/container"; echo keep >"$WORK/container/settings"
echo 2.0 >"$WORK/version"
"$WORK/$NAME" & FAKE_PID=$!
sleep 0.3
check "update succeeds while zclack runs" run n
wait "$FAKE_PID" 2>/dev/null || true; FAKE_PID=""
check "update quits the running zclack" bash -c "! pgrep -x '$NAME' >/dev/null"
check "update installs the new version" is_version 2.0
check "update leaves no temporary files" no_leftovers
check "update keeps settings" test -f "$WORK/container/settings"

echo 3.0 >"$WORK/version"
CHECK_WITH=false check "failed privacy check stops the install" fails n
check "failed privacy check keeps the old version" is_version 2.0
MV_WITH="$WORK/badmv" check "failed swap reports failure" fails n
check "failed swap restores the old version" is_version 2.0
check "failed swap leaves no temporary files" no_leftovers

"$WORK/$NAME" stubborn & FAKE_PID=$!
sleep 0.3
check "zclack that won't quit stops the install" fails n
check "zclack that won't quit keeps the old version" is_version 2.0
kill -KILL "$FAKE_PID"; wait "$FAKE_PID" 2>/dev/null || true; FAKE_PID=""

check "uninstall succeeds" run n --uninstall
check "uninstall removes the app" test ! -e "$WORK/Applications/Zclack.app"
check "uninstall keeps data by default" test -f "$WORK/container/settings"
check "uninstall deletes data after a yes" run y --uninstall
check "data is gone after a yes" test ! -e "$WORK/container"
check "unknown options are refused" fails n --nope

[[ $FAIL == 0 ]] || exit 1
echo "Installer tests passed."
```

- [ ] **Step 2: Run it to see it fail**

Run: `Tools/ci/test-install.sh`
Expected: `FAIL  fresh install succeeds` with "No such file or directory".

- [ ] **Step 3: Write the installer** to `Tools/install.sh` and `chmod +x` it:

```bash
#!/usr/bin/env bash
# Builds, checks and installs zclack into /Applications, or updates it. Run it again to update.
# Usage: install.sh [--uninstall]
# Settings, history and imported models live in zclack's container and are kept on update.
# Test overrides (Tools/ci/test-install.sh): ZCLACK_INSTALL_DIR, ZCLACK_CONTAINER,
# ZCLACK_BUILD_COMMAND, ZCLACK_CHECK_COMMAND, ZCLACK_OPEN_COMMAND, ZCLACK_MV,
# ZCLACK_PROCESS_NAME, ZCLACK_QUIT_TIMEOUT.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
export ZCLACK_SIGN_IDENTITY="${ZCLACK_SIGN_IDENTITY:-zclack Local Signing}"
DEST="${ZCLACK_INSTALL_DIR:-/Applications}"
CONTAINER="${ZCLACK_CONTAINER:-$HOME/Library/Containers/dev.zclack.app}"
BUILD="${ZCLACK_BUILD_COMMAND:-$ROOT/Tools/ci/build-app.sh}"
CHECK="${ZCLACK_CHECK_COMMAND:-$ROOT/Tools/ci/check-privacy.sh}"
OPEN="${ZCLACK_OPEN_COMMAND:-open}"
MV="${ZCLACK_MV:-mv}"
PROCESS="${ZCLACK_PROCESS_NAME:-Zclack}"
QUIT_TIMEOUT="${ZCLACK_QUIT_TIMEOUT:-10}"
MODELS="${ZCLACK_MODELS:-$HOME/Library/Application Support/zclack-spike}"
TARGET="$DEST/Zclack.app"
NEW="$DEST/.Zclack.app.new"
OLD="$DEST/.Zclack.app.old"

say() { echo "==> $1"; }
die() { echo "install.sh: $1" >&2; exit 1; }
# ask <question>: true only for an explicit yes. No answer (or no terminal) means no.
ask() {
  local answer=""
  read -r -p "$1 [y/N] " answer || true
  [[ "$answer" == [yY] || "$answer" == [yY][eE][sS] ]]
}

running() { pgrep -x -U "$UID" "$PROCESS" >/dev/null; }

# Quits zclack, wherever it runs from: two copies would compete for the hotkey.
quit_zclack() {
  running || return 0
  say "Quitting zclack"
  pkill -TERM -x -U "$UID" "$PROCESS" || true
  local waited=0
  while running; do
    (( waited < QUIT_TIMEOUT * 5 )) || return 1
    sleep 0.2
    waited=$((waited + 1))
  done
}

# Leaves the installed app as it was, whatever interrupted the install.
cleanup() {
  if [[ -d "$OLD" && ! -e "$TARGET" ]]; then mv "$OLD" "$TARGET"; fi
  rm -rf "$NEW"
  if [[ -e "$TARGET" ]]; then rm -rf "$OLD"; fi
}

check_prerequisites() {
  [[ "$(uname -m)" == arm64 ]] || die "zclack needs a Mac with Apple Silicon."
  (( $(sw_vers -productVersion | cut -d. -f1) >= 26 )) || die "zclack needs macOS 26 or later."
  [[ -x "$DEVELOPER_DIR/usr/bin/xcodebuild" ]] || die "Xcode is missing. Install it from the App Store, open it once, then run this again."
  command -v xcodegen >/dev/null || die "XcodeGen is missing. Run: brew install xcodegen"
  [[ -w "$DEST" ]] || die "you can't write to $DEST. Use an administrator account."
  if [[ "$ZCLACK_SIGN_IDENTITY" != "-" ]]; then
    local identities
    identities="$(security find-identity -v -p codesigning)"
    [[ "$identities" == *"\"$ZCLACK_SIGN_IDENTITY\""* ]] \
      || die "no signing certificate named \"$ZCLACK_SIGN_IDENTITY\". Create it once: see \"Signing certificate\" in README.md."
  fi
}

fetch_models_if_missing() {
  [[ -d "$MODELS/Models/parakeet-tdt-0.6b-v3" && -d "$MODELS/Models/silero-vad" ]] && return 0
  [[ -z "${ZCLACK_MODELS:-}" ]] || die "no speech models in $MODELS/Models."
  echo "zclack's speech models are not on this Mac yet."
  echo "They are about 470 MB, downloaded once from huggingface.co into:"
  echo "  $MODELS/Models"
  ask "Download them now?" || die "stopped. zclack can't be built without its speech models."
  xcrun swift run --package-path "$ROOT/Tools/spike" zclack-spike fetch-models
}

install_app() {
  check_prerequisites
  fetch_models_if_missing
  say "Building zclack (a few minutes the first time)"
  local built
  built="$("$BUILD")"
  [[ "$built" == */Zclack.app && -d "$built" ]] || die "the build did not produce Zclack.app."
  say "Checking privacy guarantees"
  "$CHECK" "$built" || die "the privacy checks failed. Nothing was installed."

  trap cleanup EXIT
  trap 'exit 130' INT TERM
  rm -rf "$NEW"
  ditto "$built" "$NEW"
  codesign --verify --strict "$NEW" || die "the copied app's signature is not valid. Nothing was installed."
  quit_zclack || die "zclack did not quit. Quit it from its menu, then run this again."
  say "Installing to $TARGET"
  rm -rf "$OLD"
  if [[ -e "$TARGET" ]]; then "$MV" "$TARGET" "$OLD"; fi
  "$MV" "$NEW" "$TARGET" || die "could not install the new version. The old one is back in place."
  rm -rf "$OLD"
  # Keep one Release copy, so macOS never opens or lists the build folder's.
  rm -rf "$built"

  local version build
  version="$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$TARGET/Contents/Info.plist")"
  build="$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$TARGET/Contents/Info.plist")"
  "$OPEN" "$TARGET"
  say "Installed zclack $version ($build) in $DEST"
}

uninstall_app() {
  quit_zclack || die "zclack did not quit. Quit it from its menu, then run this again."
  if [[ -e "$TARGET" ]]; then
    rm -rf "$TARGET"
    say "Removed $TARGET"
  else
    say "zclack is not installed in $DEST"
  fi
  if [[ -d "$CONTAINER" ]]; then
    echo "Your settings, history and imported models are still in:"
    echo "  $CONTAINER"
    if ask "Delete them permanently? This can't be undone."; then
      rm -rf "$CONTAINER" 2>/dev/null || true
      if [[ -d "$CONTAINER" ]]; then
        echo "macOS did not allow it. In Finder, choose Go > Go to Folder, paste the path above, and move the folder to the Trash."
      else
        say "Deleted your settings, history and imported models"
      fi
    else
      say "Kept your settings, history and imported models"
    fi
  fi
  echo "Not removed: the signing certificate, the downloaded speech models in $MODELS, and Apple's speech model."
}

case "${1:-}" in
  "") install_app ;;
  --uninstall) uninstall_app ;;
  *) echo "Usage: install.sh [--uninstall]" >&2; exit 2 ;;
esac
```

- [ ] **Step 4: Run the test**

Run: `Tools/ci/test-install.sh`
Expected: only `PASS` lines, then `Installer tests passed.`

- [ ] **Step 5: Confirm a build works after the build copy is gone.** The installer removes it each time.

```bash
APP="$(Tools/ci/build-app.sh)"; rm -rf "$APP"; APP="$(Tools/ci/build-app.sh)"; Tools/ci/check-privacy.sh "$APP" | grep -c PASS
```

Expected: the second build recreates the app and the checks pass.

- [ ] **Step 6: Run it with everything else.** In `Tools/ci/run-all.sh`, after the "Check self-test" line add:

```bash
step "Installer tests";     Tools/ci/test-install.sh 2>/dev/null
```

- [ ] **Step 7: Commit**

```bash
git add Tools/install.sh Tools/ci/test-install.sh Tools/ci/run-all.sh
git commit -m "feat(tools): one-command install, update and uninstall"
```

---

### Task 3: Microphone level

**Files:**
- Create: `Packages/ZclackCore/Sources/ZclackCore/AudioLevel.swift`, `Packages/ZclackCore/Tests/ZclackCoreTests/AudioLevelTests.swift`
- Modify: `Packages/ZclackCore/Sources/ZclackCore/DictationSession.swift`, `Packages/ZclackCore/Sources/ZclackAudio/MicrophoneSource.swift`, `Packages/ZclackCore/Tests/ZclackAudioTests/MicrophoneSourceTests.swift`

- [ ] **Step 1: Write the failing tests.** `AudioLevelTests.swift`:

```swift
import Foundation
import Testing
@testable import ZclackCore

@Suite struct AudioLevelTests {
    private func tone(_ amplitude: Float) -> [Float] {
        (0..<1600).map { amplitude * sin(Float($0) * 2 * .pi * 440 / 16_000) }
    }

    @Test func silenceAndNothingAreZero() {
        #expect(AudioLevel.normalized([]) == 0)
        #expect(AudioLevel.normalized(Array(repeating: 0, count: 1600)) == 0)
    }

    @Test func aFullScaleToneIsOne() {
        #expect(AudioLevel.normalized(tone(1)) == 1)
    }

    @Test func louderIsHigherAndRoomNoiseIsZero() {
        let quiet = AudioLevel.normalized(tone(0.02))
        let loud = AudioLevel.normalized(tone(0.2))
        #expect(quiet > 0 && quiet < loud && loud < 1)
        #expect(AudioLevel.normalized(tone(0.001)) == 0)
    }
}
```

In `MicrophoneSourceTests`, inside the suite:

```swift
    @Test func levelFollowsTheMicrophoneAndIsZeroWhenOff() async throws {
        let engine = FakeEngine(format: format(48_000))
        let source = MicrophoneSource(engine: engine)
        #expect(source.level == 0)
        let collector = Collector(try source.start())
        engine.push(4_800)
        #expect(source.level > 0)
        source.stop()
        #expect(source.level == 0)
        await collector.waitUntilFinished()
    }
```

- [ ] **Step 2: Run to see them fail**

Run: `xcrun swift test --package-path Packages/ZclackCore --filter "AudioLevel|MicrophoneSource"`
Expected: does not compile, `cannot find 'AudioLevel' in scope`.

- [ ] **Step 3: Implement.** `AudioLevel.swift`:

```swift
import Foundation

/// How loud a chunk of audio is, for the panel's meter.
public enum AudioLevel {
    /// Speech sits roughly between these: quieter shows nothing, louder fills the meter.
    static let quietest: Float = -50
    static let loudest: Float = -12

    /// 0 (silence) to 1 (loud), from the chunk's average power in decibels.
    public static func normalized(_ samples: [Float]) -> Float {
        guard !samples.isEmpty else { return 0 }
        let power = samples.reduce(Float(0)) { $0 + $1 * $1 } / Float(samples.count)
        guard power > 0 else { return 0 }
        let decibels = 10 * log10(power)
        return min(1, max(0, (decibels - quietest) / (loudest - quietest)))
    }
}
```

In `DictationSession.swift`, add to `protocol AudioCapture`:

```swift
    /// How loud the microphone is now, 0 to 1, for the panel's meter. 0 when it is off. Only
    /// this one number is kept, never stored.
    var level: Float { get }
```

add to `extension AudioCapture`:

```swift
    public var level: Float { 0 }
```

and add to `DictationSession`, after `lastResult`:

```swift
    /// The microphone's level while listening, else 0. Not observed: the meter reads it on a timer.
    public var level: Float { phase == .listening ? capture.level : 0 }
```

In `MicrophoneSource.swift`, add to the fields guarded by `lock`:

```swift
    private var _level: Float = 0
```

after `interruption`:

```swift
    /// How loud the last chunk was (0 to 1); 0 when the microphone is off.
    public var level: Float { lock.withLock { _level } }
```

in `emit`, after the `guard`: `_level = AudioLevel.normalized(samples)`. In `finish`, after `running = false`: `_level = 0`.

- [ ] **Step 4: Run the tests**

Run: `xcrun swift test --package-path Packages/ZclackCore`
Expected: all pass.

- [ ] **Step 5: Commit**

```bash
git add Packages/ZclackCore
git commit -m "feat(core): microphone level for the panel's meter"
```

---

### Task 4: What the panel says

**Files:**
- Create: `App/Sources/Panel/PanelContent.swift`, `App/Tests/PanelContentTests.swift`
- Modify: `App/Sources/Dictation/AppModel.swift`, `App/Sources/Panel/TranscriptView.swift`, `App/Tests/AppModelTests.swift`

- [ ] **Step 1: Write the failing tests** in `App/Tests/PanelContentTests.swift`:

```swift
import Testing
import ZclackCore
@testable import Zclack

@Suite struct PanelContentTests {
    private func content(_ state: AppModel.PanelState, hasText: Bool = false, note: String? = nil) -> PanelContent? {
        PanelContent(state: state, hasText: hasText, stopHint: "Release to paste", accuracyNote: note)
    }

    private func report(
        _ outcome: InsertionOutcome?, text: String = "Hello", failure: String? = nil,
        interruption: CaptureInterruption? = nil, canPaste: Bool = true
    ) -> PanelReport {
        PanelReport(result: DictationResult(text: text, outcome: outcome, hitDeadline: false, failure: failure,
                                            interruption: interruption), canPaste: canPaste)
    }

    @Test func hiddenShowsNothing() {
        #expect(content(.hidden) == nil)
    }

    @Test func listeningIsAPillUntilThereAreWords() throws {
        let pill = try #require(content(.listening, note: "Basic accuracy"))
        #expect(pill.shape == .pill && pill.symbol == .meter && pill.message == "Listening")
        #expect(pill.showsStop) // a dictation started from the menu must be stoppable right away
        let card = try #require(content(.listening, hasText: true, note: "Basic accuracy"))
        #expect(card.shape == .card && card.symbol == .meter && card.message == nil)
        #expect(card.showsTranscript && card.showsStop && card.stopHint == "Release to paste")
        #expect(card.accuracyNote == "Basic accuracy")
    }

    @Test func shortStatesArePillsWithoutText() throws {
        for (state, symbol, message) in [
            (AppModel.PanelState.finishing, PanelContent.Symbol.spinner, "Finishing"),
            (.pasted, .checkmark, "Pasted"),
            (.nothingHeard, .none, "Didn't catch that"),
        ] {
            let pill = try #require(content(state, hasText: true))
            #expect(pill.shape == .pill && pill.symbol == symbol && pill.message == message)
            #expect(!pill.showsTranscript && !pill.showsStop && !pill.showsCopy)
        }
    }

    @Test func keptTextOffersCopy() throws {
        let card = try #require(content(.kept("Copied. Press ⌘V to paste."), hasText: true))
        #expect(card.shape == .card && card.showsTranscript && card.showsCopy && !card.showsStop)
    }

    @Test func pastedAndNothingHeardAreShort() {
        #expect(report(.pasted) == PanelReport(state: .pasted, hideAfter: .milliseconds(800)))
        #expect(report(nil, text: "") == PanelReport(state: .nothingHeard, hideAfter: .milliseconds(1500)))
    }

    @Test func copiedSaysHowToPaste() {
        #expect(report(.copiedOnly, canPaste: false)
            == PanelReport(state: .kept("Copied. Press ⌘V to paste."), hideAfter: .seconds(10)))
        #expect(report(.copiedOnly).state
            == .kept("Copied. Press ⌘V to paste. To paste automatically, release the hotkey sooner."))
        #expect(report(.copiedOnly, interruption: .inputLost).state
            == .kept("The microphone was disconnected, so dictation stopped. Copied. Press ⌘V to paste."))
    }

    @Test func aPasswordFieldKeepsTheTextUntilDismissed() {
        #expect(report(.blockedBySecureInput)
            == PanelReport(state: .kept("Not pasted: a password field is active."), hideAfter: nil))
    }

    @Test func microphoneChangesSayWhatHappenedToTheText() {
        #expect(report(.pasted, interruption: .inputChanged).state
            == .notice("The microphone changed, so dictation stopped. Your text was pasted."))
        #expect(report(nil, text: "", interruption: .inputLost).state
            == .notice("The microphone was disconnected, so dictation stopped."))
    }

    @Test func anEngineFailureKeepsUnpastedText() {
        func failed(_ text: String) -> PanelReport {
            PanelReport(failed: DictationResult(text: text, outcome: nil, hitDeadline: false, failure: "No format."))
        }
        #expect(failed("Hello")
            == PanelReport(state: .kept("Dictation stopped: No format. Your text was not pasted."), hideAfter: nil))
        #expect(failed("") == PanelReport(state: .notice("Dictation stopped: No format."), hideAfter: .seconds(5)))
    }

    @Test func voiceOverHearsOutcomesButNotListening() {
        #expect(AppModel.PanelState.listening.announcement == nil)
        #expect(AppModel.PanelState.finishing.announcement == nil)
        #expect(AppModel.PanelState.pasted.announcement == "Pasted")
        #expect(AppModel.PanelState.notice("Oops.").announcement == "Oops.")
    }
}
```

- [ ] **Step 2: Run the app tests.** Expected: does not compile, `cannot find 'PanelContent' in scope`.

- [ ] **Step 3: Write `App/Sources/Panel/PanelContent.swift`:**

```swift
import ZclackCore

/// What the dictation panel shows. It is a small pill until there is text, or a problem to
/// explain, and a card after that. Pure, so every state is tested without a window.
struct PanelContent: Equatable {
    enum Shape: Equatable { case pill, card }
    enum Symbol: Equatable { case meter, spinner, checkmark, none }

    var shape: Shape
    var symbol: Symbol
    var message: String?
    var showsTranscript = false
    /// "Basic accuracy", while Parakeet should refine the text but can't yet.
    var accuracyNote: String?
    var stopHint: String?
    var showsStop = false
    var showsCopy = false

    /// nil while the panel is hidden.
    init?(state: AppModel.PanelState, hasText: Bool, stopHint: String, accuracyNote: String?) {
        switch state {
        case .hidden:
            return nil
        case .listening where hasText:
            self.init(shape: .card, symbol: .meter, showsTranscript: true, accuracyNote: accuracyNote,
                      stopHint: stopHint, showsStop: true)
        case .listening:
            self.init(shape: .pill, symbol: .meter, message: "Listening", showsStop: true)
        case .finishing:
            self.init(shape: .pill, symbol: .spinner, message: "Finishing")
        case .pasted:
            self.init(shape: .pill, symbol: .checkmark, message: "Pasted")
        case .nothingHeard:
            self.init(shape: .pill, symbol: .none, message: "Didn't catch that")
        case .notice(let message):
            self.init(shape: .card, symbol: .none, message: message)
        case .kept(let message):
            self.init(shape: .card, symbol: .none, message: message, showsTranscript: hasText, showsCopy: true)
        }
    }

    private init(
        shape: Shape, symbol: Symbol, message: String? = nil, showsTranscript: Bool = false,
        accuracyNote: String? = nil, stopHint: String? = nil, showsStop: Bool = false, showsCopy: Bool = false
    ) {
        self.shape = shape
        self.symbol = symbol
        self.message = message
        self.showsTranscript = showsTranscript
        self.accuracyNote = accuracyNote
        self.stopHint = stopHint
        self.showsStop = showsStop
        self.showsCopy = showsCopy
    }
}

/// How a finished dictation is reported: the panel state, and when it hides by itself (nil: it
/// stays until Copy, Dismiss or the next dictation).
struct PanelReport: Equatable {
    var state: AppModel.PanelState
    var hideAfter: Duration?

    static func reason(_ interruption: CaptureInterruption) -> String {
        switch interruption {
        case .inputChanged: "The microphone changed, so dictation stopped."
        case .inputLost: "The microphone was disconnected, so dictation stopped."
        }
    }

    /// After a stop, or after the microphone ended the dictation. `canPaste` is whether zclack
    /// has the permission to paste: copied text means something else went wrong if it does.
    init(result: DictationResult, canPaste: Bool) {
        let reason = result.interruption.map(Self.reason)
        let lead = reason.map { $0 + " " } ?? ""
        switch result.outcome {
        case .pasted:
            if reason != nil {
                self.init(state: .notice(lead + "Your text was pasted."), hideAfter: .seconds(4))
            } else {
                self.init(state: .pasted, hideAfter: .milliseconds(800))
            }
        case .copiedOnly:
            // With the permission, zclack copies only when the hotkey was still held at the
            // paste. If the microphone ended the dictation, holding it was no mistake.
            let advice = canPaste && reason == nil ? " To paste automatically, release the hotkey sooner." : ""
            self.init(state: .kept(lead + "Copied. Press ⌘V to paste." + advice), hideAfter: .seconds(10))
        case .blockedBySecureInput:
            self.init(state: .kept(lead + "Not pasted: a password field is active."), hideAfter: nil)
        case nil:
            if let failure = result.failure {
                self.init(state: .notice("Dictation stopped: \(Self.sentence(failure))"), hideAfter: .seconds(5))
            } else if let reason {
                self.init(state: .notice(reason), hideAfter: .seconds(4))
            } else {
                self.init(state: .nothingHeard, hideAfter: .milliseconds(1500))
            }
        }
    }

    /// The engine failed while listening: nothing was inserted.
    init(failed result: DictationResult) {
        let failure = Self.sentence(result.failure ?? "unknown error")
        if result.text.isEmpty {
            self.init(state: .notice("Dictation stopped: \(failure)"), hideAfter: .seconds(5))
        } else {
            self.init(state: .kept("Dictation stopped: \(failure) Your text was not pasted."), hideAfter: nil)
        }
    }

    init(state: AppModel.PanelState, hideAfter: Duration?) {
        self.state = state
        self.hideAfter = hideAfter
    }

    private static func sentence(_ text: String) -> String {
        text.hasSuffix(".") ? text : text + "."
    }
}

extension AppModel.PanelState {
    /// What VoiceOver says. Nothing while listening: the microphone would hear it.
    var announcement: String? {
        switch self {
        case .hidden, .listening, .finishing: nil
        case .pasted: "Pasted"
        case .nothingHeard: "Didn't catch that"
        case .notice(let message), .kept(let message): message
        }
    }
}
```

- [ ] **Step 4: Use it in `AppModel.swift`.**

Add to `PanelState`, after `finishing`:

```swift
        /// zclack sent ⌘V. macOS doesn't say whether the app took it.
        case pasted
        /// The dictation ended without any words.
        case nothingHeard
```

Add an init parameter `announce: (@MainActor (String) -> Void)? = nil` (last), a property, and its assignment in `init`:

```swift
    /// Speaks an outcome through VoiceOver; recorded in tests.
    @ObservationIgnored private let announce: @MainActor (String) -> Void
```

```swift
        self.announce = announce ?? { AccessibilityNotification.Announcement($0).post() }
```

(`import Accessibility` at the top.) In `present(_:hideAfter:)`, after `panelState = state`:

```swift
        if let text = state.announcement { announce(text) }
```

Replace `refinementNote` with:

```swift
    /// Shown while Parakeet should refine this dictation but can't: it is still loading (about
    /// 20 s after launch) or unavailable. Nothing when it refines, or when Apple only is chosen.
    var accuracyNote: String? {
        session.isRefining || speechMode == .appleOnly ? nil : "Basic accuracy"
    }

    /// nil while the panel is hidden.
    var panelContent: PanelContent? {
        PanelContent(state: panelState, hasText: !session.snapshot.isEmpty, stopHint: stopHint, accuracyNote: accuracyNote)
    }
```

Replace `stopHint` with:

```swift
    /// Shown next to the panel's Stop button. In hold-to-talk mode, a dictation started from the
    /// menu also stops when the hotkey is pressed and released.
    var stopHint: String {
        guard hotkeyMode == .holdToTalk, hotkeyHeld else { return "\(shortcutDisplay) to finish" }
        return permissions.accessibility ? "Release to paste" : "Release to copy"
    }
```

Delete `message(for:)`. Replace `show(_ result:)` and `pipelineEnded(_:)` with:

```swift
    /// Shows how a finished dictation went: after a stop, or after the microphone ended it.
    private func show(_ result: DictationResult) {
        permissions.refresh()
        let report = PanelReport(result: result, canPaste: permissions.accessibility)
        present(report.state, hideAfter: report.hideAfter)
    }

    /// The dictation ended by itself while listening. After an engine failure the text heard so
    /// far was not inserted; after the microphone ended it, it was, as on a normal stop.
    private func pipelineEnded(_ result: DictationResult) {
        saveToHistory(result)
        guard result.interruption == nil else { return show(result) }
        let report = PanelReport(failed: result)
        present(report.state, hideAfter: report.hideAfter)
    }
```

Other notices get plainer wording:

| Old | New |
|---|---|
| `zclack is still loading its speech model…` | `Still loading. Try again in a few seconds.` |
| `Finish setup to start dictating.` | unchanged |
| `Microphone access is off. Allow zclack in Privacy & Security → Microphone.` | `Microphone access is off. Turn it on in System Settings → Privacy & Security → Microphone.` |

So the app compiles before Task 5, change `TranscriptView.header` minimally: use `model.accuracyNote` in place of `refinementNote` (nothing when nil), and add `case .pasted: Text("Pasted")` and `case .nothingHeard: Text("Didn't catch that")`; add both cases to the `false` branch of `showsTranscript`.

- [ ] **Step 5: Update `AppModelTests.swift`.**

| Test | Change |
|---|---|
| `panelStopButtonStopsTheSession` | expects `.pasted`, not `.hidden` |
| `stopHintNamesTheHotkeyGesture` | `"or press X"` becomes `"X to finish"`; `"or release X"` becomes `"Release to paste"`. Call `model.permissions.refresh()` after `makeModel()`. |
| `panelHintNamesTheNewShortcut` | `"⌃⌥⇧⌘F20 to finish"` |
| `panelSaysWhetherParakeetRefinesThisDictation` | `accuracyNote`: `nil` when refined, `"Basic accuracy"` for loading and unavailable |
| Apple-only test (`refining == [true, false]`) | `accuracyNote == nil` |
| `pastedTextHidesThePanel` | rename `pastedTextShowsPastedThenHides`: `.pasted`, `hasPendingAutoHide`, then `await eventually { model.panelState == .hidden }`, `panel.hides == 1` |
| `copiedOnlyHidesByItselfAndExplainsWhy` | first message is `"Copied. Press ⌘V to paste."`; second is `"Copied. Press ⌘V to paste. To paste automatically, release the hotkey sooner."` |
| `pipelineFailureWithTextKeepsIt` | suffix `"Your text was not pasted."` |
| microphone tests | the sentences from `PanelContentTests` |
| `pressWhileFinishingShowsANotice` (after `stop.value`), `pressWhileDrainingShowsANotice` (after `stopDictation`) | `.pasted` |

Add an `announce` argument to `makeModel` (default `{ _ in }`) and this test:

```swift
    @Test func voiceOverHearsTheOutcomeOnly() async {
        var spoken: [String] = []
        let model = makeModel(announce: { spoken.append($0) })
        await startAndHear(model)
        #expect(spoken.isEmpty) // the microphone would hear it
        await model.stopDictation()
        #expect(spoken == ["Pasted"])
    }
```

- [ ] **Step 6: Run the app tests.** Expected: `** TEST SUCCEEDED **`.

- [ ] **Step 7: Commit**

```bash
git add App && git commit -m "feat(app): clearer panel states and wording"
```

---

### Task 5: The compact panel

**Files:**
- Create: `App/Sources/Panel/LevelMeter.swift`, `App/Tests/LevelMeterTests.swift`, `App/Tests/RenderTests.swift`
- Modify: `App/Sources/Panel/TranscriptView.swift`, `App/Sources/Panel/PanelController.swift`, `App/Tests/PanelControllerTests.swift`

- [ ] **Step 1: Write the failing tests.** `LevelMeterTests.swift`:

```swift
import Testing
@testable import Zclack

@MainActor
@Suite struct LevelMeterTests {
    @Test func barsAreFlatInSilenceAndStayInBounds() {
        for bar in LevelMeter.weights.indices {
            #expect(LevelMeter.height(bar: bar, level: 0, time: 3) == LevelMeter.minHeight)
            for time in stride(from: 0.0, to: 2, by: 0.05) {
                let height = LevelMeter.height(bar: bar, level: 2, time: time) // above 1 is clamped
                #expect(height > LevelMeter.minHeight && height <= LevelMeter.maxHeight)
            }
        }
    }
}
```

In `PanelControllerTests`, give `LinesView` a variable width (`.frame(width: lines.width)`, with `var width: CGFloat = 200` in `Lines`), replace `pinningMovesOnlyTheBottomEdge` with the first test below, and add the second:

```swift
    @Test func pinningKeepsTheBottomCenter() {
        let frame = NSRect(x: 40, y: -60, width: 520, height: 200)
        #expect(PanelController.frame(frame, pinnedTo: NSPoint(x: 400, y: 96))
            == NSRect(x: 140, y: 96, width: 520, height: 200))
        #expect(PanelController.frame(NSRect(x: 140, y: 96, width: 520, height: 200),
                                      pinnedTo: NSPoint(x: 400, y: 96)) == nil)
    }

    /// The pill becomes a card when words arrive, and a pill again: always around one center.
    @Test func changingWidthKeepsTheCenter() async {
        let lines = Lines()
        let controller = PanelController(host: NSHostingController(rootView: LinesView(lines: lines)))
        controller.panel.layoutIfNeeded()
        controller.pinBottomCenter(at: NSPoint(x: 700, y: 96))
        for width in [CGFloat(520), 200, 401, 200] {
            lines.width = width
            await settle(controller)
            #expect(abs(controller.panel.frame.midX - 700) <= 0.5)
            #expect(controller.panel.frame.minY == 96)
        }
    }
```

In the other tests, `pinBottom(at: 96)` becomes `pinBottomCenter(at: NSPoint(x: 700, y: 96))`, the width check becomes `== lines.width`, and `draggingMovesThePin` also checks `midX` is unchanged after the resize.

- [ ] **Step 2: Run the app tests.** Expected: does not compile (`LevelMeter`, `pinnedTo:`).

- [ ] **Step 3: Write `App/Sources/Panel/LevelMeter.swift`:**

```swift
import SwiftUI

/// Five bars that follow the microphone's level. With Reduce Motion, a still microphone.
/// Decoration only: hidden from VoiceOver, which has the panel's text.
struct LevelMeter: View {
    /// Read about 20 times a second while visible, so no other view is redrawn for it.
    let level: @MainActor () -> Float
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if reduceMotion {
                Image(systemName: "mic.fill").foregroundStyle(.tint)
            } else {
                TimelineView(.animation(minimumInterval: 1 / 20)) { context in
                    let level = level()
                    let time = context.date.timeIntervalSinceReferenceDate
                    HStack(spacing: 2) {
                        ForEach(0..<Self.weights.count, id: \.self) { bar in
                            Capsule().fill(.tint)
                                .frame(width: 3, height: Self.height(bar: bar, level: level, time: time))
                        }
                    }
                }
            }
        }
        .frame(width: 24, height: Self.maxHeight)
        .accessibilityHidden(true)
    }

    static let minHeight: CGFloat = 4
    static let maxHeight: CGFloat = 18
    /// The middle bar moves most.
    static let weights: [CGFloat] = [0.45, 0.75, 1, 0.7, 0.4]

    /// Flat in silence; otherwise the level, with a slight ripple so a held note still moves.
    static func height(bar: Int, level: Float, time: TimeInterval) -> CGFloat {
        let ripple = 0.85 + 0.15 * sin(time * 9 + Double(bar) * 1.7)
        return minHeight + (maxHeight - minHeight) * CGFloat(min(1, max(0, level))) * weights[bar] * CGFloat(ripple)
    }
}
```

- [ ] **Step 4: Keep the center in `PanelController.swift`.** Replace `pinnedMinY` and the functions that use it:

```swift
    /// The bottom center stays here; set by `position()` or by dragging the panel.
    private var pin: NSPoint?
    /// The controller itself is moving the panel: not a drag.
    private var isRepositioning = false
```

```swift
    /// Keeps the bottom center at `point` from now on.
    func pinBottomCenter(at point: NSPoint) {
        pin = point
        keepPinned()
    }

    /// `frame` moved so its bottom center is at `pin`, or nil if it is already there.
    nonisolated static func frame(_ frame: NSRect, pinnedTo pin: NSPoint) -> NSRect? {
        let origin = NSPoint(x: (pin.x - frame.width / 2).rounded(), y: pin.y)
        guard frame.origin != origin else { return nil }
        return NSRect(origin: origin, size: frame.size)
    }

    private func keepPinned() {
        guard let pin else { return }
        pinnedSize = panel.frame.size
        if let pinned = Self.frame(panel.frame, pinnedTo: pin) {
            isRepositioning = true
            panel.setFrameOrigin(pinned.origin)
            isRepositioning = false
        }
        panel.invalidateShadow() // the pill and the card have different outlines
    }

    private func panelMoved() {
        // A move without a resize is the user dragging the panel: keep the bottom center there.
        // A move that comes with a resize is AppKit's top-anchored resize; the resize handler
        // pins it back.
        guard pin != nil, !isRepositioning, panel.frame.size == pinnedSize else { return }
        pin = NSPoint(x: panel.frame.midX, y: panel.frame.minY)
    }

    /// Bottom center of the screen under the mouse. The panel grows upward as text arrives.
    private func position() {
        panel.layoutIfNeeded() // sizes the window to its content before the first show
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return }
        pinBottomCenter(at: NSPoint(x: visible.midX, y: visible.minY + 96))
    }
```

The resize observer calls `keepPinned()`. Update the type's comment: AppKit also keeps the left edge, so a wider panel would grow to the right. In `make`, use `NSRect(x: 0, y: 0, width: 160, height: 40)`.

- [ ] **Step 5: Rewrite the views in `TranscriptView.swift`.** Keep `confirmedText` and `attributed`. Replace the rest:

```swift
import SwiftUI
import ZclackCore

/// The dictation panel, connected to the app.
struct TranscriptView: View {
    let model: AppModel

    var body: some View {
        if let content = model.panelContent {
            PanelBody(content: content, snapshot: model.session.snapshot, level: { model.session.level },
                      stop: model.stopFromPanel, copy: model.copyLastText, dismiss: model.dismissPanel)
        }
    }
    // keep: static func confirmedText(_:), static func attributed(_:)
}

/// Draws `PanelContent`: a pill, or a card that grows with the text.
struct PanelBody: View {
    static let transcriptWidth: CGFloat = 520
    static let messageWidth: CGFloat = 380
    let content: PanelContent
    let snapshot: TranscriptSnapshot
    var level: @MainActor () -> Float = { 0 }
    var stop: () -> Void = {}
    var copy: () -> Void = {}
    var dismiss: () -> Void = {}

    var body: some View {
        switch content.shape {
        case .pill:
            HStack(spacing: 10) {
                symbol
                if let message = content.message { Text(message).font(.callout) }
                if content.showsStop { PanelStopButton(action: stop) }
            }
            .padding(.horizontal, 14)
            .frame(height: 38)
            .fixedSize()
            .background(.regularMaterial, in: Capsule())
        case .card:
            card
                .padding(16)
                .frame(width: content.showsTranscript ? Self.transcriptWidth : Self.messageWidth, alignment: .leading)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 10) {
            if content.showsTranscript {
                Text(TranscriptView.attributed(snapshot))
                    .font(.title3)
                    .lineLimit(5)
                    .truncationMode(.head)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
                    // Fades in cleaned text only: live gray text changes with every hypothesis.
                    .animation(.easeOut(duration: 0.2), value: TranscriptView.confirmedText(snapshot))
            }
            if let message = content.message {
                Text(message).font(.callout)
                    .foregroundStyle(content.showsTranscript ? .secondary : .primary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if content.showsStop {
                HStack(spacing: 10) {
                    symbol
                    if let note = content.accuracyNote { Text(note).foregroundStyle(.secondary) }
                    Spacer()
                    if let hint = content.stopHint { Text(hint).foregroundStyle(.secondary) }
                    PanelStopButton(action: stop)
                }
                .font(.callout)
            }
            if content.showsCopy {
                HStack {
                    Spacer()
                    Button("Copy", action: copy)
                    Button("Dismiss", action: dismiss).keyboardShortcut(.cancelAction)
                }
            }
        }
    }

    @ViewBuilder private var symbol: some View {
        switch content.symbol {
        case .meter: LevelMeter(level: level)
        case .spinner: ProgressView().controlSize(.small).accessibilityHidden(true)
        case .checkmark: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).accessibilityHidden(true)
        case .none: EmptyView()
        }
    }
}
```

The fade respects Reduce Motion: read `@Environment(\.accessibilityReduceMotion)` in `PanelBody` and pass `reduceMotion ? nil : .easeOut(duration: 0.2)`. In `PanelStopButton`, keep its comment, `allowsWindowActivationEvents` and `help`, and use `Label("Stop", systemImage: "stop.fill").labelStyle(.iconOnly)`, which keeps "Stop" for VoiceOver.

- [ ] **Step 6: Add `App/Tests/RenderTests.swift`,** which draws the panel for review:

```swift
import AppKit
import SwiftUI
import Testing
import ZclackCore
@testable import Zclack

/// Draws the app's screens to PNG attachments for a visual check. Off unless asked for:
/// `Tools/ci/render-screens.sh`.
@MainActor
@Suite(.enabled(if: ProcessInfo.processInfo.environment["ZCLACK_RENDER"] == "1"))
struct RenderTests {
    static func png(_ view: some View, dark: Bool) throws -> Data {
        let host = NSHostingView(rootView: view.padding(24).background(Color(nsColor: .windowBackgroundColor)))
        host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let window = NSWindow(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.setContentSize(host.fittingSize)
        host.layoutSubtreeIfNeeded()
        let image = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: image)
        return try #require(image.representation(using: .png, properties: [:]))
    }

    static func attach(_ name: String, _ view: some View) throws {
        for dark in [false, true] {
            Attachment.record(try png(view, dark: dark), named: "\(name)-\(dark ? "dark" : "light").png")
        }
    }

    @Test func panel() throws {
        let text = TranscriptSnapshot(runs: [
            .init(text: "Let's move the review to Thursday,", style: .confirmed),
            .init(text: "and send the notes to", style: .tentative),
        ])
        let states: [(String, AppModel.PanelState, TranscriptSnapshot)] = [
            ("1-starting", .listening, .empty), ("2-speaking", .listening, text), ("3-finishing", .finishing, text),
            ("4-pasted", .pasted, text), ("5-nothing", .nothingHeard, .empty),
            ("6-copied", .kept("Copied. Press ⌘V to paste."), text),
            ("7-problem", .notice("The microphone was disconnected, so dictation stopped."), .empty),
        ]
        for (name, state, snapshot) in states {
            let content = try #require(PanelContent(
                state: state, hasText: !snapshot.isEmpty, stopHint: "Release to paste", accuracyNote: "Basic accuracy"))
            try Self.attach("panel-\(name)", PanelBody(content: content, snapshot: snapshot, level: { 0.7 }))
        }
    }
}
```

Then write `Tools/ci/render-screens.sh` (`chmod +x`):

```bash
#!/usr/bin/env bash
# Draws the app's screens (light and dark) into build/screens for a visual check.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"; cd "$ROOT"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
RESULT="$ROOT/build/screens.xcresult"; OUT="$ROOT/build/screens"
rm -rf "$RESULT" "$OUT"
xcodegen generate --quiet
TEST_RUNNER_ZCLACK_RENDER=1 xcodebuild -project Zclack.xcodeproj -scheme Zclack -destination 'platform=macOS' \
  -derivedDataPath build/TestDerivedData -resultBundlePath "$RESULT" -only-testing:ZclackTests/RenderTests test \
  2>&1 | grep -E ': error:|✘|\*\* TEST'
xcrun xcresulttool export attachments --path "$RESULT" --output-path "$OUT"
# The export names files by id; give them back their names.
python3 -I - "$OUT" <<'PY'
import json, os, re, sys
out = sys.argv[1]
for test in json.load(open(os.path.join(out, "manifest.json"))):
    for a in test["attachments"]:
        name = re.sub(r"_\d+_[0-9A-F-]{36}(?=\.png$)", "", a["suggestedHumanReadableName"])
        os.replace(os.path.join(out, a["exportedFileName"]), os.path.join(out, os.path.basename(name)))
PY
ls "$OUT"
```

- [ ] **Step 7: Run the app tests, then draw the panel**

Run: the app tests, then `Tools/ci/render-screens.sh`.
Expected: `** TEST SUCCEEDED **`, then 14 `panel-…png` files. Open each one and check: nothing cut off, text readable in both modes, the pill is compact, the Stop button is visible. The blur behind the panel is not drawn in these images; that is expected.

- [ ] **Step 8: Commit**

```bash
git add App Tools/ci/render-screens.sh && git commit -m "feat(app): compact dictation panel with a level meter"
```

---

### Task 6: Open at Login

**Files:** Create `App/Sources/Settings/LoginItem.swift`, `App/Tests/LoginItemTests.swift`; modify `App/Sources/Dictation/AppModel.swift`.

- [ ] **Step 1: Write the failing tests:**

```swift
import Foundation
import ServiceManagement
import Testing
@testable import Zclack

@MainActor
private final class FakeLoginItem: LoginItemService {
    var status: SMAppService.Status = .notRegistered
    /// What registering leads to.
    var afterRegister: SMAppService.Status = .enabled
    var fails = false

    func register() throws {
        if fails { throw CocoaError(.featureUnsupported) }
        status = afterRegister
    }
    func unregister() throws { status = .notRegistered }
}

@MainActor
@Suite struct LoginItemTests {
    private let service = FakeLoginItem()
    private func item(at path: String = "/Applications/Zclack.app") -> LoginItem {
        LoginItem(service: service, appURL: URL(filePath: path))
    }

    @Test func offByDefaultThenOnAndOff() {
        let item = item()
        #expect(!item.isOn)
        item.set(true)
        #expect(item.isOn && !item.needsApproval && item.error == nil)
        item.set(false)
        #expect(!item.isOn)
    }

    @Test func approvalIsReported() {
        service.afterRegister = .requiresApproval
        let item = item()
        item.set(true)
        #expect(item.isOn && item.needsApproval)
    }

    @Test func aRefusalLeavesItOffAndSaysSo() {
        service.fails = true
        let item = item()
        item.set(true)
        #expect(!item.isOn && item.error != nil)
    }

    @Test func followsChangesMadeInSystemSettings() {
        let item = item()
        service.status = .enabled
        item.refresh()
        #expect(item.isOn)
    }

    @Test func onlyAnInstalledCopyCanOpenAtLogin() {
        #expect(item().isInstalled)
        #expect(!item(at: "/Users/me/zeroclack/build/Release/Zclack.app").isInstalled)
    }
}
```

- [ ] **Step 2: Run the app tests.** Expected: does not compile (`LoginItem`).

- [ ] **Step 3: Write `App/Sources/Settings/LoginItem.swift`:**

```swift
import Foundation
import Observation
import ServiceManagement

/// macOS's login-item registration for zclack itself; faked in tests.
@MainActor
protocol LoginItemService {
    var status: SMAppService.Status { get }
    func register() throws
    func unregister() throws
}

@MainActor
struct SystemLoginItem: LoginItemService {
    var status: SMAppService.Status { SMAppService.mainApp.status }
    func register() throws { try SMAppService.mainApp.register() }
    func unregister() throws { try SMAppService.mainApp.unregister() }
}

/// Open at Login (ADR-018). macOS owns the setting: this only reads and asks to change it.
@MainActor
@Observable
final class LoginItem {
    private(set) var status: SMAppService.Status
    private(set) var error: String?
    /// A login item registered from a build folder would break at the next build.
    let isInstalled: Bool
    private let service: any LoginItemService

    init(service: (any LoginItemService)? = nil, appURL: URL = Bundle.main.bundleURL) {
        let service = service ?? SystemLoginItem()
        self.service = service
        status = service.status
        isInstalled = appURL.deletingLastPathComponent().path(percentEncoded: false)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/")) == "Applications"
    }

    /// On, or waiting for the user's approval in System Settings.
    var isOn: Bool { status == .enabled || status == .requiresApproval }
    var needsApproval: Bool { status == .requiresApproval }

    /// Re-reads the setting: the user can change it in System Settings at any time.
    func refresh() {
        if status != service.status { status = service.status }
    }

    func set(_ on: Bool) {
        error = nil
        do {
            if on { try service.register() } else { try service.unregister() }
        } catch {
            self.error = "macOS did not change it: \(error.localizedDescription)"
        }
        refresh()
        if needsApproval { error = nil } // register() throws when approval is needed; that has its own message
    }

    func openSystemSettings() { SMAppService.openSystemSettingsLoginItems() }
}
```

In `AppModel`, add `let loginItem: LoginItem`, an init parameter `loginItem: LoginItem? = nil`, and `self.loginItem = loginItem ?? LoginItem()`. In the `didBecomeActive` observer add `self?.loginItem.refresh()`.

- [ ] **Step 4: Run the app tests.** Expected: `** TEST SUCCEEDED **`.

- [ ] **Step 5: Commit** with `git add App && git commit -m "feat(app): Open at Login"`.

---

### Task 7: Setup steps and restart

**Files:** Create `App/Sources/Setup/SetupFlow.swift`, `App/Tests/SetupFlowTests.swift`; modify `App/Sources/Dictation/AppModel.swift`, `App/Tests/AppModelTests.swift`.

- [ ] **Step 1: Write the failing tests** in `SetupFlowTests.swift`:

```swift
import Testing
@testable import Zclack

@Suite struct SetupFlowTests {
    private func status(_ microphone: Bool, _ speechModel: Bool, _ paste: Bool) -> SetupFlow.Status {
        SetupFlow.Status(microphone: microphone, speechModel: speechModel, paste: paste)
    }

    @Test func startsAtTheFirstUnfinishedStep() {
        #expect(SetupFlow(status: status(false, false, false)).step == .microphone)
        #expect(SetupFlow(status: status(true, false, false)).step == .speechModel)
        #expect(SetupFlow(status: status(true, true, false)).step == .paste)
        #expect(SetupFlow(status: status(true, true, true)).step == .tryIt)
        #expect(SetupFlow(status: status(false, true, true)).step == .microphone)
    }

    @Test func movesOnAsStepsAreDone() {
        var flow = SetupFlow(status: status(false, false, false))
        flow.update(status(true, false, false))
        #expect(flow.step == .speechModel)
        flow.update(status(true, true, false))
        #expect(flow.step == .paste)
        flow.update(status(true, true, false)) // nothing changed
        #expect(flow.step == .paste)
    }

    @Test func skippingPasteLasts() {
        var flow = SetupFlow(status: status(true, true, false))
        flow.skipPaste(status(true, true, false))
        #expect(flow.step == .tryIt)
        flow.update(status(true, true, false))
        #expect(flow.step == .tryIt)
    }

    @Test func aLostPermissionGoesBack() {
        var flow = SetupFlow(status: status(true, true, true))
        flow.update(status(false, true, true))
        #expect(flow.step == .microphone)
    }

    @Test func restartingForPasteContinuesOrSaysItIsStillOff() {
        let granted = SetupFlow(status: status(true, true, true), resuming: .paste)
        #expect(granted.step == .tryIt && !granted.pasteStillOff)
        let stillOff = SetupFlow(status: status(true, true, false), resuming: .paste)
        #expect(stillOff.step == .paste && stillOff.pasteStillOff)
        #expect(!SetupFlow(status: status(true, true, false)).pasteStillOff)
    }

    @Test func stepsAreNumbered() {
        #expect(SetupFlow.Step.allCases.map(\.number) == [1, 2, 3, 4])
    }
}
```

In `AppModelTests`:

```swift
    // MARK: Setup (ADR-018)

    @Test func setupOpensUntilFinishedOnce() {
        let model = makeModel()
        model.permissions.refresh()
        #expect(!model.needsSetup)
        #expect(model.shouldOpenSetup) // never finished
        model.finishSetup()
        #expect(!model.shouldOpenSetup)
        #expect(!makeModel().setupUnfinished) // remembered
    }

    @Test func aMissingPastePermissionNeverReopensFinishedSetup() {
        let model = makeModel(accessibility: false)
        model.permissions.refresh()
        model.finishSetup()
        #expect(!model.shouldOpenSetup)
    }

    @Test func restartRemembersTheStepOnce() {
        let model = makeModel(accessibility: false)
        model.rememberSetupStep(.paste)
        let restarted = makeModel(accessibility: false)
        #expect(restarted.takeRememberedSetupStep() == .paste)
        #expect(restarted.takeRememberedSetupStep() == nil)
    }
```

- [ ] **Step 2: Run the app tests.** Expected: does not compile (`SetupFlow`).

- [ ] **Step 3: Write `App/Sources/Setup/SetupFlow.swift`:**

```swift
/// Which setup step to show. Pure: the app feeds it what macOS currently allows.
struct SetupFlow: Equatable {
    enum Step: String, CaseIterable {
        case microphone, speechModel, paste, tryIt

        var number: Int { Self.allCases.firstIndex(of: self)! + 1 }
    }

    struct Status: Equatable {
        var microphone: Bool
        /// False only when Apple's speech model needs the user or is downloading; true while it
        /// is being checked or loaded.
        var speechModel: Bool
        var paste: Bool
    }

    private(set) var step: Step
    /// zclack restarted to pick up the paste permission, and it is still off.
    private(set) var pasteStillOff: Bool
    private var skippedPaste = false

    /// `resuming`: the step stored by Restart zclack, if this launch came from it.
    init(status: Status, resuming: Step? = nil) {
        step = Self.first(status, skippedPaste: false)
        pasteStillOff = resuming == .paste && step == .paste
    }

    /// Something changed: go to the first step that still needs doing.
    mutating func update(_ status: Status) {
        step = Self.first(status, skippedPaste: skippedPaste)
        if step != .paste { pasteStillOff = false }
    }

    mutating func skipPaste(_ status: Status) {
        skippedPaste = true
        update(status)
    }

    private static func first(_ status: Status, skippedPaste: Bool) -> Step {
        if !status.microphone { return .microphone }
        if !status.speechModel { return .speechModel }
        if !status.paste && !skippedPaste { return .paste }
        return .tryIt
    }
}
```

- [ ] **Step 4: Wire it into `AppModel.swift`.** Add:

```swift
    /// The step the setup window shows.
    private(set) var setup = SetupFlow(status: .init(microphone: false, speechModel: true, paste: false))
    /// Setup has never been finished: it opens at launch.
    private(set) var setupUnfinished: Bool
    private static let setupFinishedKey = "setupFinished"
    private static let setupStepKey = "setupStepAfterRestart"
```

with `setupUnfinished = !defaults.bool(forKey: Self.setupFinishedKey)` in `init`, and:

```swift
    var setupStatus: SetupFlow.Status {
        SetupFlow.Status(
            microphone: permissions.microphone == .granted,
            speechModel: !speechModelNeedsSetup && engines.speechModel != .downloading,
            paste: permissions.accessibility)
    }

    var shouldOpenSetup: Bool { needsSetup || setupUnfinished }

    /// Opens setup at the first step that still needs doing, or brings it forward.
    func showSetup(resuming step: SetupFlow.Step? = nil) {
        permissions.refresh()
        if setupWindow?.isVisible != true { setup = SetupFlow(status: setupStatus, resuming: step) }
        if setupWindow == nil { setupWindow = SetupWindowController(model: self) }
        setupWindow?.show()
    }

    /// A permission or the speech model changed while setup is open.
    func updateSetup() { setup.update(setupStatus) }

    func skipPasteSetup() { setup.skipPaste(setupStatus) }

    func finishSetup() {
        setupUnfinished = false
        defaults.set(true, forKey: Self.setupFinishedKey)
        setupWindow?.close()
    }

    /// Kept in preferences because macOS ignores launch arguments from a sandboxed app.
    func rememberSetupStep(_ step: SetupFlow.Step) { defaults.set(step.rawValue, forKey: Self.setupStepKey) }

    func takeRememberedSetupStep() -> SetupFlow.Step? {
        defer { defaults.removeObject(forKey: Self.setupStepKey) }
        return defaults.string(forKey: Self.setupStepKey).flatMap(SetupFlow.Step.init(rawValue:))
    }

    /// Starts a fresh zclack and quits this one. macOS gives a running app its paste permission
    /// once, so a change in System Settings applies only after a restart. Setup reopens there.
    func relaunch() {
        rememberSetupStep(setup.step)
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) { _, error in
            let failed = error != nil
            Task { @MainActor [weak self] in
                if failed { _ = self?.takeRememberedSetupStep() } else { NSApplication.shared.terminate(nil) }
            }
        }
    }
```

Delete `showSetupArgument` and the old `relaunch` and `showSetup`. In `launch()`, replace the two setup lines (`if permissions.microphone != .granted …` and `if CommandLine.arguments…`) with:

```swift
        // Back from setup's Restart button: carry on there. Otherwise open setup if it has never
        // been finished or a permission is missing; no need to wait for the engines.
        if let step = takeRememberedSetupStep() {
            showSetup(resuming: step)
        } else {
            openSetupIfNeeded()
        }
```

In `openSetupIfNeeded`, `guard needsSetup` becomes `guard shouldOpenSetup`. While the speech model is still being checked at that point, `speechModelNeedsSetup` is false, so this opens only for the microphone or an unfinished setup, as intended. Add `func close() { window?.close() }` to `SetupWindowController`, and in its polling loop call `self.model.updateSetup()` after `refresh()`.

- [ ] **Step 5: Run the app tests.** Expected: `** TEST SUCCEEDED **`. The old checklist window still works at this point.

- [ ] **Step 6: Commit** with `git add App && git commit -m "feat(app): setup remembers its step across the restart"`.

---

### Task 8: Guided setup window

**Files:** Create `App/Sources/Setup/SetupWindowController.swift` (moved, unchanged); rewrite `App/Sources/Setup/SetupView.swift`; modify `EngineHub.swift`, `EngineHubTests.swift`, `RenderTests.swift`.

- [ ] **Step 1: Move `SetupWindowController`** and its imports into its own file. Change nothing in it.

- [ ] **Step 2: Rewrite `SetupView.swift`:**

```swift
import SwiftUI

/// Guided setup (ADR-018): one step at a time, ending with a real dictation.
struct SetupView: View {
    let model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            Group {
                switch model.setup.step {
                case .microphone: MicrophoneStep(model: model)
                case .speechModel: SpeechModelStep(model: model)
                case .paste: PasteStep(model: model)
                case .tryIt: TryItStep(model: model)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .padding(28)
        .frame(width: 460, height: 400)
        // The window's timer covers the permissions; this covers the speech model.
        .onChange(of: model.setupStatus) { model.updateSetup() }
    }
}

/// The shared layout: picture, title, text, the step's own content, then progress and buttons.
private struct SetupStep<Content: View, Buttons: View>: View {
    let step: SetupFlow.Step
    let symbol: String
    let title: String
    let text: String
    @ViewBuilder var content: () -> Content
    @ViewBuilder var buttons: () -> Buttons

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 34))
                .foregroundStyle(.tint)
                .frame(height: 44)
                .accessibilityHidden(true)
            Text(title).font(.title2.bold()).accessibilityAddTraits(.isHeader)
            Text(text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            content()
            Spacer(minLength: 0)
            HStack {
                Text("\(step.number) of \(SetupFlow.Step.allCases.count)")
                    .font(.callout).foregroundStyle(.secondary)
                    .accessibilityLabel("Step \(step.number) of \(SetupFlow.Step.allCases.count)")
                Spacer()
                buttons()
            }
        }
    }
}

private struct MicrophoneStep: View {
    let model: AppModel

    var body: some View {
        SetupStep(
            step: .microphone, symbol: "mic.fill", title: "Let zclack hear you",
            text: "It listens only while you dictate. Your voice is turned into text on this Mac and never leaves it."
        ) {
            if model.permissions.microphone == .denied {
                Text("Microphone access is off. Turn on Zclack in System Settings → Privacy & Security → Microphone.")
                    .fixedSize(horizontal: false, vertical: true)
            }
        } buttons: {
            if model.permissions.microphone == .denied {
                Button("Open System Settings") { model.permissions.openSettings(Permissions.microphonePane) }
                    .buttonStyle(.borderedProminent)
            } else {
                Button("Allow Microphone") {
                    Task {
                        await model.permissions.requestMicrophone()
                        model.prepareMicrophone()
                    }
                }
                .buttonStyle(.borderedProminent)
            }
        }
    }
}

private struct SpeechModelStep: View {
    let model: AppModel

    var body: some View {
        // The text is the consent: it says who downloads what, before the button does it.
        SetupStep(
            step: .speechModel, symbol: "arrow.down.circle.fill", title: "Get Apple's speech model",
            text: "macOS downloads Apple's English speech model from Apple, once. After that, dictation works "
                + "without the internet. zclack itself never connects to it."
        ) {
            switch model.engines.speechModel {
            case .downloading:
                HStack {
                    ProgressView().controlSize(.small)
                    Text("Downloading. This can take a few minutes.")
                }
            case .failed(let message):
                Text("That didn't work: \(message)").fixedSize(horizontal: false, vertical: true)
            case .unsupported:
                Text("This Mac doesn't support Apple's English speech model, so zclack can't dictate here.")
                    .fixedSize(horizontal: false, vertical: true)
            default:
                EmptyView()
            }
        } buttons: {
            switch model.engines.speechModel {
            case .downloading, .unsupported:
                EmptyView()
            case .failed:
                Button("Try Again") { Task { await model.engines.prepareSpeechModel() } }
                    .buttonStyle(.borderedProminent)
            default:
                Button("Download") { Task { await model.engines.downloadSpeechModel() } }
                    .buttonStyle(.borderedProminent)
            }
        }
    }
}

private struct PasteStep: View {
    let model: AppModel
    @State private var openedSettings = false

    var body: some View {
        SetupStep(
            step: .paste, symbol: "text.cursor", title: "Let zclack paste for you",
            text: "zclack pastes your words into the app you're using. macOS asks you to allow that, and applies it "
                + "when zclack restarts."
        ) {
            VStack(alignment: .leading, spacing: 6) {
                if model.setup.pasteStillOff {
                    Label("Pasting is still off.", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
                Text("1. Open System Settings. zclack takes you to **Device Control and Data Access** "
                    + "(**Accessibility** on older versions of macOS).")
                Text("2. Turn on **Zclack**. If it isn't listed, drag it in from the Finder window that opens.")
                Text("3. Come back and restart zclack. Setup continues right here.")
            }
            .fixedSize(horizontal: false, vertical: true)
        } buttons: {
            Button("Skip, I'll Press ⌘V") { model.skipPasteSetup() }
            if openedSettings {
                Button("Open System Settings") { model.permissions.requestAccessibility() }
                Button("Restart zclack") { model.relaunch() }.buttonStyle(.borderedProminent)
            } else {
                Button("Open System Settings") {
                    openedSettings = true
                    model.permissions.requestAccessibility()
                }
                .buttonStyle(.borderedProminent)
            }
        }
    }
}

private struct TryItStep: View {
    let model: AppModel
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        SetupStep(
            step: .tryIt, symbol: "waveform", title: "Try it",
            text: model.hotkeyMode == .holdToTalk
                ? "Hold \(model.shortcutDisplay), say something, then let go."
                : "Press \(model.shortcutDisplay), say something, then press it again."
        ) {
            VStack(alignment: .leading, spacing: 10) {
                // A real text field and a real paste: the same path as in any other app.
                TextEditor(text: $text)
                    .font(.body)
                    .frame(height: 84)
                    .padding(6)
                    .background(.background.secondary, in: RoundedRectangle(cornerRadius: 8))
                    .focused($focused)
                    .accessibilityLabel("Try dictating here")
                if let note { Text(note).font(.callout).foregroundStyle(.secondary) }
                Toggle("Open at Login", isOn: Binding(get: { model.loginItem.isOn }, set: { model.loginItem.set($0) }))
                    .disabled(!model.loginItem.isInstalled)
                if let error = model.loginItem.error { Text(error).font(.callout).foregroundStyle(.orange) }
            }
            .fixedSize(horizontal: false, vertical: true)
        } buttons: {
            Button("Done") { model.finishSetup() }.buttonStyle(.borderedProminent)
        }
        .onAppear { focused = true }
    }

    private var note: String? {
        if let problem = model.hotkeyError ?? model.hotkeyWarning { return problem }
        if !model.engines.canDictate { return "Loading Apple's speech model…" }
        if !model.permissions.accessibility { return "When zclack says \"Copied\", press ⌘V." }
        if model.speechMode == .parakeet, [.notStarted, .preparing].contains(model.engines.refinement) {
            return "Better accuracy is still loading (about 20 seconds, first time only)."
        }
        return nil
    }
}
```

If **Done** as the default button would take Return from the text field, leave it without `.defaultAction`, as written.

- [ ] **Step 3: Remove what nothing uses.** Delete `EngineHub.AICleanup.setupDone` and `setupDetail`, `EngineHub.SpeechModel.setupDetail`, the test `aiCleanupSetupRowFollowsTheSettings`, and `AppModel.recheck()` (after `grep -rn "recheck()" App` shows no other caller). Keep `Refinement.setupDetail`: Settings uses it.

- [ ] **Step 4: Draw every step.** Add to `RenderTests`:

```swift
    private func model(_ microphone: Permissions.Microphone, paste: Bool) -> AppModel {
        let suite = "dev.zclack.render.\(UUID().uuidString)"
        let status = Permissions.Status(microphone: microphone, accessibility: paste)
        let model = AppModel(
            defaults: UserDefaults(suiteName: suite)!,
            engines: EngineHub(aiAvailability: { .unavailable("Apple Intelligence is off.") }, prewarmAI: {}),
            permissions: Permissions(probe: { status }))
        model.permissions.refresh()
        model.updateSetup()
        return model
    }

    @Test func setup() throws {
        try Self.attach("setup-1-microphone", SetupView(model: model(.notDetermined, paste: false)))
        try Self.attach("setup-1-denied", SetupView(model: model(.denied, paste: false)))
        try Self.attach("setup-3-paste", SetupView(model: model(.granted, paste: false)))
        try Self.attach("setup-4-try", SetupView(model: model(.granted, paste: true)))
    }
```

- [ ] **Step 5: Run the app tests and `Tools/ci/render-screens.sh`.** Check every image: no clipped text, one prominent button, readable in both modes. Raise the window's height if the paste step doesn't fit.

- [ ] **Step 6: Commit** with `git add App && git commit -m "feat(app): guided setup, one step at a time"`.

---

### Task 9: Menu

**Files:** Create `App/Sources/MenuStatus.swift`, `App/Tests/MenuStatusTests.swift`; modify `MenuContent.swift`, `ZclackApp.swift`, `AppModel.swift`, `AppModelTests.swift`.

- [ ] **Step 1: Write the failing tests** in `MenuStatusTests.swift`:

```swift
import Testing
import ZclackCore
@testable import Zclack

@Suite struct MenuStatusTests {
    private func status(
        _ phase: DictationSession.Phase = .idle, needsSetup: Bool = false, ready: Bool = true,
        canPaste: Bool = true, hotkey: MenuStatus.Hotkey = .working
    ) -> MenuStatus {
        MenuStatus(phase: phase, needsSetup: needsSetup, speechModelReady: ready, canPaste: canPaste, hotkey: hotkey)
    }

    @Test func workingStatesAreShortAndHaveNoProblem() {
        #expect(status().line == "Ready")
        #expect(status(canPaste: false).line == "Ready (copies only)")
        #expect(status(ready: false).line == "Loading speech model…")
        #expect(status(.listening).line == "Listening")
        #expect(status(.finishing).line == "Finishing…")
        #expect(status(.draining).line == "Finishing…")
        #expect(status(canPaste: false).problem == nil) // skipping paste is a choice, not a problem
    }

    @Test func eachProblemHasOneFix() {
        #expect(status(needsSetup: true).problem?.title == "Finish Setup…")
        #expect(status(hotkey: .unavailable).problem?.title == "Choose Another Hotkey…")
        #expect(status(hotkey: .reserved).problem?.title == "Choose Another Hotkey…")
        #expect(status(hotkey: .sharedWithMacOS).problem?.title == "Fix Hotkey Conflict…")
    }

    @Test func setupComesBeforeTheHotkey() {
        #expect(status(needsSetup: true, hotkey: .unavailable).problem == .setup)
    }

    @Test func onlyBlockingProblemsWarnInTheMenuBar() {
        #expect(status(needsSetup: true).blocksDictation)
        #expect(status(hotkey: .unavailable).blocksDictation)
        #expect(!status(hotkey: .sharedWithMacOS).blocksDictation)
        #expect(!status().blocksDictation)
    }
}
```

In `AppModelTests`:

```swift
    @Test func copyLastDictationIsOfferedOnlyForTextThatMayBeCopied() async {
        let model = makeModel()
        #expect(!model.canCopyLastDictation)
        await startAndHear(model)
        #expect(!model.canCopyLastDictation) // not while dictating
        await model.stopDictation()
        #expect(model.canCopyLastDictation)

        let blocked = makeModel(inserter: FakeInserter(outcome: .blockedBySecureInput))
        await startAndHear(blocked)
        await blocked.stopDictation()
        #expect(!blocked.canCopyLastDictation) // it may be a password
    }
```

- [ ] **Step 2: Run the app tests.** Expected: does not compile (`MenuStatus`).

- [ ] **Step 3: Write `App/Sources/MenuStatus.swift`:**

```swift
import ZclackCore

/// The menu's first line and, when something needs the user, the one item that fixes it.
struct MenuStatus: Equatable {
    enum Hotkey: Equatable {
        case working
        /// Not registered: another app has it.
        case unavailable
        /// The keyboard layout turned it into ⌘V, ⌘C or similar.
        case reserved
        /// macOS uses the same shortcut.
        case sharedWithMacOS
    }

    enum Problem: Equatable {
        case setup, chooseHotkey, hotkeyConflict

        var title: String {
            switch self {
            case .setup: "Finish Setup…"
            case .chooseHotkey: "Choose Another Hotkey…"
            case .hotkeyConflict: "Fix Hotkey Conflict…"
            }
        }
    }

    var line: String
    var problem: Problem?
    /// The hotkey can't start a dictation at all: the menu-bar icon shows a warning.
    var blocksDictation: Bool { problem == .setup || problem == .chooseHotkey }

    init(phase: DictationSession.Phase, needsSetup: Bool, speechModelReady: Bool, canPaste: Bool, hotkey: Hotkey) {
        if needsSetup {
            problem = .setup
        } else {
            problem = switch hotkey {
            case .working: nil
            case .unavailable, .reserved: .chooseHotkey
            case .sharedWithMacOS: .hotkeyConflict
            }
        }
        line = switch (phase, problem) {
        case (.listening, _): "Listening"
        case (.finishing, _), (.draining, _): "Finishing…"
        case (.idle, .setup): "Setup needed"
        case (.idle, .chooseHotkey): "Hotkey not working"
        case (.idle, .hotkeyConflict): "Hotkey also used by macOS"
        case (.idle, nil): !speechModelReady ? "Loading speech model…" : canPaste ? "Ready" : "Ready (copies only)"
        }
    }
}
```

In `AppModel`, delete `statusLine` and add:

```swift
    enum SettingsTab: String { case general, dictation, privacy, about }
    /// The Settings tab in front; a menu item that fixes something chooses it.
    var settingsTab: SettingsTab = .general

    var menuStatus: MenuStatus {
        let hotkey: MenuStatus.Hotkey = hotkeyError != nil ? .unavailable
            : hotkeyWarning == nil ? .working
            : hotkeyWarningIsReserved ? .reserved : .sharedWithMacOS
        return MenuStatus(phase: session.phase, needsSetup: needsSetup, speechModelReady: engines.canDictate,
                          canPaste: permissions.accessibility, hotkey: hotkey)
    }

    /// Not while dictating, and never text a password field blocked: it may be a password. The
    /// panel still offers that one until it is dismissed.
    var canCopyLastDictation: Bool {
        guard session.phase == .idle, let last = session.lastResult else { return false }
        return !last.text.isEmpty && last.outcome != .blockedBySecureInput
    }

    func copyLastDictation() {
        guard canCopyLastDictation, let text = session.lastResult?.text else { return }
        NSPasteboard.general.writeLocal(string: text) // this Mac only, like every zclack write
    }
```

- [ ] **Step 4: Rewrite `MenuContent.body`:**

```swift
    var body: some View {
        let status = model.menuStatus
        Text(status.line)
        if let problem = status.problem {
            Button(problem.title) { fix(problem) }
        }
        switch model.session.phase {
        case .listening:
            Button("Stop Dictation") { model.toggleFromMenu() }
        case .finishing, .draining:
            Button("Start Dictation") {}.disabled(true)
        case .idle:
            // The hotkey is part of the title: as a menu shortcut it could fire twice, once
            // here and once as the global hotkey.
            Button("Start Dictation (\(model.shortcutDisplay))") { model.toggleFromMenu() }
                .disabled(!model.engines.canDictate)
        }
        Button("Copy Last Dictation") { model.copyLastDictation() }
            .disabled(!model.canCopyLastDictation)
        Divider()
        if model.showsHistory {
            Button("History…") { show(WindowID.history) }
        }
        Button("Settings…") { show(WindowID.settings) }
            .keyboardShortcut(",")
        Divider()
        Button("Quit zclack") { NSApplication.shared.terminate(nil) }
            .keyboardShortcut("q")
    }

    private func fix(_ problem: MenuStatus.Problem) {
        switch problem {
        case .setup:
            model.showSetup()
        case .chooseHotkey, .hotkeyConflict:
            model.settingsTab = .general // says what is wrong, next to the hotkey
            show(WindowID.settings)
        }
    }
```

In `ZclackApp`, the icon becomes `systemImage: menuBarSymbol`, with:

```swift
    private var menuBarSymbol: String {
        if model.isDictating { return "waveform.circle.fill" }
        return model.menuStatus.blocksDictation ? "waveform.badge.exclamationmark" : "waveform"
    }
```

- [ ] **Step 5: Run the app tests.** Expected: `** TEST SUCCEEDED **`.

- [ ] **Step 6: Commit** with `git add App && git commit -m "feat(app): shorter menu that shows one fix at a time"`.

---

### Task 10: Settings

**Files:** Create `App/Sources/Settings/{SettingsNote,GeneralSettings,DictationSettings,PrivacySettings,AboutSettings}.swift`; modify `SettingsView.swift`, `ModelSettings.swift`, `RenderTests.swift`.

- [ ] **Step 1: Split the file.** Move `Note` to `SettingsNote.swift` as an internal `SettingsNote`, and use it in `ModelSettings.swift` in place of its copy `ModelNote`. Move `PrivacySettings` to its own file, changing only `Note` to `SettingsNote` and dropping its last section (Privacy and Acknowledgements buttons move to About). `SettingsView` becomes:

```swift
import SwiftUI

/// The Settings window (ADR-014, ADR-018).
struct SettingsView: View {
    let model: AppModel

    var body: some View {
        TabView(selection: Bindable(model).settingsTab) {
            GeneralSettings(model: model)
                .tabItem { Label("General", systemImage: "gearshape") }.tag(AppModel.SettingsTab.general)
            DictationSettings(model: model)
                .tabItem { Label("Dictation", systemImage: "waveform") }.tag(AppModel.SettingsTab.dictation)
            PrivacySettings(history: model.history)
                .tabItem { Label("Privacy", systemImage: "hand.raised") }.tag(AppModel.SettingsTab.privacy)
            AboutSettings()
                .tabItem { Label("About", systemImage: "info.circle") }.tag(AppModel.SettingsTab.about)
        }
        .frame(width: 540, height: 460)
    }
}
```

- [ ] **Step 2: Write `GeneralSettings.swift`.** Its first two sections are today's hotkey and hotkey-mode sections, moved unchanged. After them:

```swift
            Section {
                Toggle("Open at Login", isOn: Binding(get: { model.loginItem.isOn }, set: { model.loginItem.set($0) }))
                    .disabled(!model.loginItem.isInstalled)
                if !model.loginItem.isInstalled {
                    SettingsNote("Available once zclack is installed in the Applications folder.")
                } else if model.loginItem.needsApproval {
                    SettingsNote("macOS needs your approval in Login Items.", warning: true)
                    Button("Open Login Items…") { model.loginItem.openSystemSettings() }
                } else if let error = model.loginItem.error {
                    SettingsNote(error, warning: true)
                }
            }
            Section("Permissions") {
                PermissionRow(title: "Microphone", granted: model.permissions.microphone == .granted,
                              off: "Off: zclack can't hear you") { model.showSetup() }
                PermissionRow(title: "Paste into apps", granted: model.permissions.accessibility,
                              off: "Off: zclack copies, you press ⌘V") { model.showSetup() }
                Button("Run Setup Again…") { model.showSetup() }
            }
```

with, in the same file:

```swift
private struct PermissionRow: View {
    let title: String
    let granted: Bool
    let off: String
    let fix: () -> Void

    var body: some View {
        LabeledContent(title) {
            if granted {
                Label("Allowed", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            } else {
                Text(off).foregroundStyle(.secondary)
                Button("Allow…", action: fix)
            }
        }
    }
}
```

and `.onAppear { model.permissions.refresh(); model.loginItem.refresh() }` on the form.

- [ ] **Step 3: Write `DictationSettings.swift`:** today's `CleanupSettings` sections (including `aiDetail` and its `onAppear`), then today's "Recognition" section from `SpeechSettings`, then models in a collapsed group. `ModelsSection` keeps its content and becomes the group's content instead of a `Section`:

```swift
            Section {
                DisclosureGroup("Advanced", isExpanded: $showsAdvanced) {
                    ModelsSection(models: model.models)
                }
            }
```

with `@State private var showsAdvanced = false`. If `ModelsSection`'s rows lay out badly inside the group, wrap them in a `VStack(alignment: .leading, spacing: 10)`.

- [ ] **Step 4: Write `AboutSettings.swift`:**

```swift
import SwiftUI

/// Name, version and the documents that ship with the app.
struct AboutSettings: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(spacing: 10) {
            Image(nsImage: NSApplication.shared.applicationIconImage)
                .resizable().frame(width: 96, height: 96)
                .accessibilityHidden(true)
            Text("zclack").font(.title.bold())
            Text(Self.version(Bundle.main.infoDictionary ?? [:]))
                .foregroundStyle(.secondary).textSelection(.enabled)
            Text("Private dictation. Your voice and text never leave this Mac.")
                .multilineTextAlignment(.center)
            HStack {
                Button("Privacy…") { openWindow(id: WindowID.privacy) }
                Button("Acknowledgements…") { openWindow(id: WindowID.acknowledgements) }
            }
            .padding(.top, 8)
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    static func version(_ info: [String: Any]) -> String {
        let version = info["CFBundleShortVersionString"] as? String ?? "?"
        let build = info["CFBundleVersion"] as? String ?? "?"
        return "Version \(version) (\(build))"
    }
}
```

- [ ] **Step 5: Test and draw.** Create `App/Tests/AboutSettingsTests.swift`:

```swift
import Testing
@testable import Zclack

@MainActor
@Suite struct AboutSettingsTests {
    @Test func versionShowsTheBuild() {
        #expect(AboutSettings.version(["CFBundleShortVersionString": "0.2.0", "CFBundleVersion": "214"])
            == "Version 0.2.0 (214)")
    }
}
```

and add to `RenderTests`:

```swift
    @Test func settings() throws {
        let model = model(.granted, paste: false)
        for tab in [AppModel.SettingsTab.general, .dictation, .privacy, .about] {
            model.settingsTab = tab
            try Self.attach("settings-\(tab.rawValue)", SettingsView(model: model))
        }
    }
```

Run the app tests and `Tools/ci/render-screens.sh`, and check each tab's image. If a form is taller than the window, it must scroll, not clip.

- [ ] **Step 6: Check wording.** `grep -rnE '"[^"]*(Parakeet|Silero|SpeechAnalyzer)' App/Sources --include='*.swift'` may match only Settings and model import. Update the app's remaining strings that name old places: "in the menu", "Settings → Cleanup", "Settings → Speech".

- [ ] **Step 7: Commit** with `git add App && git commit -m "feat(app): reorganized Settings with permissions, Open at Login and About"`.

---

### Task 11: Documents

**Files:** Modify `DECISIONS.md`, `README.md`, `PRIVACY.md`, `docs/backlog.md`; create `docs/verification/2026-12-22-ux-and-install.md`.

- [ ] **Step 1: `DECISIONS.md`.** Add, in the file's existing format:
  - **ADR-017: Local installer.** Owner's choice, 2026-12-22: "Just me for now". `Tools/install.sh` builds, signs with the owner's certificate, checks and installs to `/Applications`. ADR-003's choice (Developer ID and notarization) stands; it waits until zclack is shared. The script never creates or trusts a certificate, and leaves the installed app alone if anything fails.
  - **ADR-018: UX.** Compact panel (owner chose A over a fixed card), guided setup, short menu, Settings tabs. Record: setup's step is stored in preferences because macOS ignores launch arguments from sandboxed apps, so the old restart never reopened setup by itself; "Pasted" means ⌘V was sent; the hotkey is text in the menu, not a menu shortcut, so it can't fire twice; the level is one number, never stored; Copy Last Dictation refuses text a password field blocked.

- [ ] **Step 2: `README.md`.** Order: what it is; **Install** (requirements, `Tools/install.sh`, update by running it again, `--uninstall`); **Signing certificate** (today's "Stable local signing" steps, once, before the first install); **Using zclack** (rewritten for the new setup, panel, menu and Settings); then everything for developers. Remove the claims the new app no longer matches. Add `Tools/install.sh`, `Tools/icon` and `Tools/ci/render-screens.sh` to the layout table.

- [ ] **Step 3: `PRIVACY.md`.** Update menu and Settings paths (cleanup is in Settings → Dictation, model import under Advanced, documents in About). Add: the panel's meter uses one loudness number that is never stored; Open at Login is off by default and is kept by macOS; Copy Last Dictation uses the last text, kept in memory only until the next dictation or until you quit; setup remembers that it was finished, and its step across a restart, in zclack's preferences.

- [ ] **Step 4: `docs/backlog.md`.** Update the manual steps in items 5, 8 and 9 to the new places. Mark item 4's branch cleanup as it stands (`git worktree list`). Add an item "Reviewer follow-ups" with:
  - the CloudKit check misses `let c: ModelContainer = try .init(for:)`, and a regex literal containing a quote can confuse its string stripping;
  - an answer after a question ending in `?"` can still be dropped, the restart cache clears at 1,024 entries, and the evaluation text omits the 4-segment limit;
  - aggregate and Continuity microphones are still prepared ahead, and stopping during a microphone switch can briefly stall the UI;
  - no warning when ⌥ plus a character takes away a character the layout types;
  - saved history audio has no length cap.

- [ ] **Step 5: `docs/verification/2026-12-22-ux-and-install.md`.** A table with Check, Steps, Expected and an empty Result column, one row each: first install; a second install keeps permissions and settings; setup opens and resumes after the restart; paste still off after a restart says so; Try it pastes into the field; skip, then copy and ⌘V; pill, card, Finishing, Pasted; nothing heard; password field; Stop with the mouse before any words; menu status and a hotkey conflict; Copy Last Dictation; each Settings tab; Open at Login after logging out and in; dark mode; Reduce Motion; VoiceOver on setup; uninstall with No.

- [ ] **Step 6: Check and commit**

```bash
Tools/ci/check-licenses.sh
git add DECISIONS.md README.md PRIVACY.md docs && git commit -m "docs: install, UX decisions, privacy notes and owner checks"
```

---

### Task 12: Final check

- [ ] **Step 1:** `Tools/ci/run-all.sh`. Expected: `All checks passed.`
- [ ] **Step 2:** `Tools/ci/render-screens.sh`, and look at every image in `build/screens` once more, light and dark.
- [ ] **Step 3:** Review the whole branch against the spec, section by section, with fresh eyes. Fix what is missing.
- [ ] **Step 4:** Hand over to the owner: `Tools/install.sh`, then `docs/verification/2026-12-22-ux-and-install.md`. Merge into `main` only after the owner says so.
