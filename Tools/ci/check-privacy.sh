#!/usr/bin/env bash
# Verifies zclack's privacy guarantees on a built app (see PRIVACY.md, ADR-008).
# Usage: check-privacy.sh [path/to/Zclack.app]   (builds Release if no path is given)
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
if [[ $# -ge 1 ]]; then APP="$1"; else APP="$("$ROOT/Tools/ci/build-app.sh")"; fi
FAIL=0
pass() { echo "PASS  $1"; }
fail() { echo "FAIL  $1"; FAIL=1; }
fatal() { echo "FAIL  $1"; exit 1; }

WORK="$(mktemp -d)"; trap 'rm -rf "$WORK"' EXIT

# The executable is whatever Info.plist names, not an assumed file name.
[[ -d "$APP" ]] || fatal "app bundle not found: $APP"
INFO="$APP/Contents/Info.plist"
[[ -f "$INFO" ]] || fatal "Info.plist missing: $INFO"
EXE_NAME="$(/usr/libexec/PlistBuddy -c "Print :CFBundleExecutable" "$INFO")" \
  || fatal "cannot read CFBundleExecutable from $INFO"
[[ -n "$EXE_NAME" && "$EXE_NAME" != */* ]] || fatal "invalid CFBundleExecutable: '$EXE_NAME'"
BIN="$APP/Contents/MacOS/$EXE_NAME"
[[ -f "$BIN" ]] || fatal "executable missing: $BIN (CFBundleExecutable=$EXE_NAME)"
ARCHS="$(xcrun lipo -archs "$BIN")" || fatal "cannot read architectures of $BIN"
[[ -n "$ARCHS" ]] || fatal "no architectures found in $BIN"

ENT="$WORK/entitlements.plist"
codesign -d --entitlements - --xml "$APP" >"$ENT" 2>"$WORK/codesign.err" \
  || { cat "$WORK/codesign.err" >&2; fatal "cannot read entitlements of $APP"; }

value() { /usr/libexec/PlistBuddy -c "Print :$1" "$ENT" 2>/dev/null || true; }

[[ "$(value com.apple.security.app-sandbox)" == "true" ]] && pass "App Sandbox enabled" || fail "App Sandbox not enabled"
[[ "$(value com.apple.security.device.audio-input)" == "true" ]] && pass "audio input entitlement present" || fail "audio input entitlement missing"
for key in com.apple.security.network.client com.apple.security.network.server; do
  [[ -z "$(value "$key")" ]] && pass "no $key" || fail "$key present"
done
if grep -q "com.apple.security.temporary-exception" "$ENT"; then fail "temporary-exception entitlement present"; else pass "no temporary-exception entitlements"; fi

# Binary checks run on every architecture slice of the executable.
for arch in $ARCHS; do
  if ! xcrun otool -arch "$arch" -L "$BIN" >"$WORK/otool.txt"; then
    fail "otool failed on $BIN ($arch)"; continue
  fi
  # Header lines ("<path>:" or "<path> (architecture x):") end in ':'; dependency lines do not.
  BAD_LIBS="$(grep -v ':$' "$WORK/otool.txt" | awk '{print $1}' | grep -vE '^(/System/Library/|/usr/lib/)' || true)"
  [[ -z "$BAD_LIBS" ]] && pass "links only system libraries ($arch)" || fail "non-system libraries linked ($arch): $BAD_LIBS"

  if ! xcrun nm -arch "$arch" "$BIN" >"$WORK/nm.txt"; then
    fail "nm failed on $BIN ($arch)"; continue
  fi
  if grep -qi "whisperkit" "$WORK/nm.txt"; then fail "WhisperKit code linked into the app ($arch)"; else pass "no WhisperKit code linked ($arch)"; fi
done

grep -q "FluidOffline.enforce()" "$ROOT/App/Sources/AppBootstrap.swift" \
  && pass "FluidAudio offline mode enforced at launch" || fail "AppBootstrap does not call FluidOffline.enforce()"

exit $FAIL
