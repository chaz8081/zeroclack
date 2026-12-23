#!/usr/bin/env bash
# Builds, checks and installs zclack into /Applications, or updates it. Run it again to update.
# Usage: install.sh [--uninstall | --version]
# If zclack is running, it waits for Return before quitting it, or for the user to quit it.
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
QUIT=no # this run has quit zclack

say() { echo "==> $1"; }
die() { echo "install.sh: $1" >&2; exit 1; }
# ask <question>: true only for an explicit yes. No answer (or no terminal) means no.
ask() {
  local answer=""
  read -r -p "$1 [y/N] " answer || true
  [[ "$answer" == [yY] || "$answer" == [yY][eE][sS] ]]
}

# present <path>: true for anything there, including a link that points nowhere.
present() { [[ -e "$1" || -L "$1" ]]; }

running() { pgrep -x -U "$UID" "$PROCESS" >/dev/null; }

# Quitting loses a running dictation, and the clipboard waiting to be put back: say so and wait.
# confirm_quit <install|uninstall>
confirm_quit() {
  running || return 0
  local answer=""
  # Return typed earlier, during the build, is not an answer to this.
  if [[ -t 0 ]]; then while read -r -t 1 answer; do :; done; fi
  echo "zclack is running."
  echo "Finish any dictation, then press Return to quit zclack and $1. Press Ctrl-C to stop."
  if [[ -t 0 ]]; then
    # Carries on by itself if the user quits zclack instead.
    until read -r -t 1 answer; do
      running || { say "zclack has quit"; return 0; }
      sleep 0.1 # Control-D ends a read at once
    done
  else
    read -r answer || die "stopped: could not wait for Return. zclack is still running and nothing was changed. Run this in Terminal, or quit zclack from its menu first."
  fi
  [[ -z "$answer" ]] || die "stopped. zclack is still running and nothing was changed."
}

# After a failure, says that zclack is no longer running. report_quit <exit status>
report_quit() {
  [[ $1 != 0 && $QUIT == yes ]] || return 0
  if present "$TARGET"; then
    echo "zclack was quit. To open it again: open \"$TARGET\"" >&2
  else
    echo "zclack was quit. Open it again from where you ran it." >&2
  fi
}

# Quits zclack, wherever it runs from: two copies would compete for the hotkey.
quit_zclack() {
  running || return 0
  say "Quitting zclack"
  QUIT=yes
  pkill -TERM -x -U "$UID" "$PROCESS" || true
  local waited=0
  while running; do
    (( waited < QUIT_TIMEOUT * 5 )) || { QUIT=no; return 1; }
    sleep 0.2
    waited=$((waited + 1))
  done
}

# Leaves the installed app as it was, whatever interrupted the install.
# The old copy is only ever deleted while an app is in place.
cleanup() {
  if present "$OLD" && ! present "$TARGET"; then mv "$OLD" "$TARGET" || true; fi
  rm -rf "$NEW" 2>/dev/null || true
  if present "$TARGET"; then rm -rf "$OLD" 2>/dev/null || true; fi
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
  xcrun swift run --package-path "$ROOT/Tools/spike" zclack-spike fetch-models --app-only
}

install_app() {
  check_prerequisites
  fetch_models_if_missing
  say "Building zclack (a few minutes the first time)"
  local built
  built="$("$BUILD")" || die "the build failed. If the message above says model files differ or are missing, delete \"$MODELS/Models\" and run this again."
  [[ "$built" == */Zclack.app && -d "$built" ]] || die "the build did not produce Zclack.app."

  trap 'status=$?; cleanup; report_quit $status' EXIT
  trap 'exit 130' HUP INT TERM QUIT
  # Also puts back the old version if an earlier run was killed halfway through the swap.
  cleanup
  ! present "$NEW" || die "could not delete $NEW. Delete it, then run this again."
  # If an old copy were still there, mv would put the installed app inside it.
  ! present "$OLD" || die "could not delete $OLD. Delete it, then run this again."
  ditto "$built" "$NEW"
  codesign --verify --strict "$NEW" || die "the copied app's signature is not valid. Nothing was installed."
  # Check the copy that gets installed, not the build it came from.
  say "Checking privacy guarantees"
  "$CHECK" "$NEW" || die "the privacy checks failed. Nothing was installed."

  confirm_quit install
  quit_zclack || die "zclack did not quit. Quit it from its menu, then run this again."
  say "Installing to $TARGET"
  local had_app=no
  if present "$TARGET"; then
    "$MV" "$TARGET" "$OLD" || die "could not move the installed app aside. Nothing was changed."
    had_app=yes
  fi
  if ! "$MV" "$NEW" "$TARGET"; then
    cleanup
    [[ $had_app == yes ]] || die "could not install zclack. Nothing was installed."
    present "$TARGET" || die "could not install the new version. The old one is at $OLD: rename it to $TARGET."
    die "could not install the new version. The old one is back in place."
  fi

  # The new version is in place: nothing from here on may stop the script.
  rm -rf "$OLD" 2>/dev/null || echo "Warning: could not delete the old copy. You can delete it yourself: $OLD" >&2
  # Keep one Release copy, so macOS never opens or lists the build folder's.
  rm -rf "$built" || echo "Warning: could not delete the build copy: $built" >&2

  say "Installed zclack $(version_of "$TARGET") in $DEST"
  "$OPEN" "$TARGET" || echo "zclack is installed but could not be opened. Open $TARGET from Finder."
}

# version_of <app>: such as "0.2.0 (249)".
version_of() {
  local version build
  version="$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$1/Contents/Info.plist" 2>/dev/null)" || version="unknown"
  build="$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$1/Contents/Info.plist" 2>/dev/null)" || build="unknown"
  echo "$version ($build)"
}

# Compares the installed app with this source code. Uses no network.
show_versions() {
  local source installed="not installed"
  source="$(sed -n 's/^ *MARKETING_VERSION: *//p' "$ROOT/project.yml" | tr -d '"') ($(git -C "$ROOT" rev-list --count HEAD))"
  if present "$TARGET"; then installed="$(version_of "$TARGET")"; fi
  echo "Installed:        $installed"
  echo "This source code: $source"
  if [[ "$installed" == "$source" ]]; then echo "zclack is up to date with this source code."; else echo "To install this version: Tools/install.sh"; fi
}

uninstall_app() {
  [[ -w "$DEST" ]] || die "you can't write to $DEST. Use an administrator account."
  trap 'report_quit $?' EXIT
  trap 'exit 130' HUP INT TERM QUIT
  confirm_quit uninstall
  quit_zclack || die "zclack did not quit. Quit it from its menu, then run this again."
  if present "$TARGET"; then
    rm -rf "$TARGET"
    QUIT=no # nothing left to open again
    say "Removed $TARGET"
  else
    say "zclack is not installed in $DEST"
  fi
  # Copies left behind by an interrupted install.
  rm -rf "$NEW" "$OLD" || echo "Warning: could not delete everything in $NEW and $OLD." >&2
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
  echo "If zclack was set to open at login, remove it under System Settings → General → Login Items: this script can't."
  echo "Not removed: the signing certificate, the downloaded speech models in $MODELS, and Apple's speech model."
}

case "${1:-}" in
  "") install_app ;;
  --uninstall) uninstall_app ;;
  --version) show_versions ;;
  *) echo "Usage: install.sh [--uninstall | --version]" >&2; exit 2 ;;
esac
