#!/usr/bin/env bash
# Checks what zclack needs, and the installed copy. Changes nothing and uses no network.
# Usage: doctor.sh [--prerequisites]
#   --prerequisites: only what installing needs (Tools/install.sh runs this first).
# Exits with 1 if anything is marked FIX. NOTE lines don't stop an install.
# Overrides, as for install.sh: ZCLACK_INSTALL_DIR, ZCLACK_MODELS, ZCLACK_SIGN_IDENTITY.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
IDENTITY="${ZCLACK_SIGN_IDENTITY:-zclack Local Signing}"
DEST="${ZCLACK_INSTALL_DIR:-/Applications}"
MODELS="${ZCLACK_MODELS:-$HOME/Library/Application Support/zclack-spike}"
TARGET="$DEST/Zclack.app"
MIN_XCODE=27.2
FAILED=0

ok() { echo "OK    $1"; }
note() { echo "NOTE  $1"; }
# fix <what is wrong> <what to do>
fix() { echo "FIX   $1"; echo "      $2"; FAILED=1; }

# at_least <version> <minimum>: compares major and minor.
at_least() {
  local major minor
  major="${1%%.*}"; minor="${1#*.}"; [[ "$minor" != "$1" ]] || minor=0
  minor="${minor%%.*}"
  (( major > ${2%%.*} || (major == ${2%%.*} && minor >= ${2#*.}) ))
}

check_mac() {
  local macos
  if [[ "$(uname -m)" == arm64 ]]; then ok "Apple Silicon"; else fix "This Mac does not have Apple Silicon." "zclack can't run on it."; fi
  macos="$(sw_vers -productVersion)"
  if at_least "$macos" 26.0; then ok "macOS $macos"; else fix "macOS $macos is too old." "Update to macOS 26 or later."; fi
}

check_xcode() {
  local version
  if [[ ! -x "$DEVELOPER_DIR/usr/bin/xcodebuild" ]]; then
    fix "Xcode is missing." "Install it from the App Store and open it once."
    return
  fi
  if ! version="$("$DEVELOPER_DIR/usr/bin/xcodebuild" -version 2>/dev/null | sed -n 's/^Xcode //p')" || [[ -z "$version" ]]; then
    fix "Xcode does not run yet." "Open Xcode once and accept its license."
    return
  fi
  if at_least "$version" "$MIN_XCODE"; then ok "Xcode $version"; else note "Xcode $version is older than $MIN_XCODE, the oldest version zclack is built with. Update it if the build fails."; fi
}

check_xcodegen() {
  if command -v xcodegen >/dev/null; then ok "XcodeGen"; else fix "XcodeGen is missing." "Run: brew install xcodegen"; fi
}

check_destination() {
  if [[ -w "$DEST" ]]; then ok "You can write to $DEST"; else fix "You can't write to $DEST." "Use an administrator account."; fi
}

check_certificate() {
  [[ "$IDENTITY" != "-" ]] || { note "Signing without a certificate: macOS will forget zclack's permissions at each update."; return 0; }
  local valid all
  valid="$(security find-identity -v -p codesigning)"
  if [[ "$valid" == *"\"$IDENTITY\""* ]]; then ok "Signing certificate \"$IDENTITY\""; return; fi
  all="$(security find-identity -p codesigning)"
  if [[ "$all" == *"\"$IDENTITY\""* ]]; then
    fix "macOS does not trust the signing certificate \"$IDENTITY\"." "Set Code Signing to Always Trust: see \"Signing certificate\" in docs/user-guide/install.md."
  else
    fix "There is no signing certificate named \"$IDENTITY\"." "Create it once: see \"Signing certificate\" in docs/user-guide/install.md."
  fi
}

check_models() {
  if [[ ! -d "$MODELS/Models/parakeet-tdt-0.6b-v3" || ! -d "$MODELS/Models/silero-vad" ]]; then
    note "The speech models are not downloaded yet (about 470 MB). Installing asks before it downloads them."
  elif (cd "$MODELS" && shasum -a 256 -c --status "$ROOT/Tools/models/models.sha256" 2>/dev/null); then
    ok "Speech models are complete and unchanged"
  else
    fix "The speech models are damaged or incomplete." "Delete \"$MODELS/Models\", then install again to download them."
  fi
}

check_installed() {
  local versions signature copies
  if [[ ! -d "$TARGET" ]]; then note "zclack is not installed in $DEST."; return; fi
  versions="$("$ROOT/Tools/install.sh" --version)"
  if [[ "$versions" == *"up to date"* ]]; then
    ok "Installed version $(sed -n 's/^Installed: *//p' <<<"$versions") matches this source code"
  else
    note "Installed version $(sed -n 's/^Installed: *//p' <<<"$versions") differs from this source code, $(sed -n 's/^This source code: *//p' <<<"$versions"). Install again to use this one."
  fi
  if codesign --verify --deep --strict "$TARGET" 2>/dev/null; then ok "The installed app is unchanged since it was signed"
  else fix "The installed app was changed or damaged after it was signed." "Install again."; fi
  signature="$(codesign -d --verbose=2 "$TARGET" 2>&1 || true)"
  if [[ "$IDENTITY" != "-" && "$signature" != *"Authority=$IDENTITY"* ]]; then
    note "The installed app is not signed with \"$IDENTITY\", so macOS may ask for the permissions again after the next install."
  fi
  copies="$(mdfind 'kMDItemCFBundleIdentifier == "dev.zclack.app"' 2>/dev/null | grep -vxF "$TARGET" || true)"
  [[ -z "$copies" ]] || note "Other copies of zclack, which Spotlight may open instead: ${copies//$'\n'/, }"
}

case "${1:-}" in
  ""|--prerequisites) ;;
  *) echo "Usage: doctor.sh [--prerequisites]" >&2; exit 2 ;;
esac
check_mac
check_xcode
check_xcodegen
check_destination
check_certificate
if [[ "${1:-}" != --prerequisites ]]; then
  check_models
  check_installed
  echo
  if [[ $FAILED == 0 ]]; then echo "Nothing to fix."; else echo "Fix what is marked FIX, then run this again."; fi
  echo "This can't see macOS permissions. zclack shows them in Settings → General."
fi
exit $FAILED
