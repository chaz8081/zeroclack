#!/usr/bin/env bash
# Verifies zclack's privacy guarantees on a built app (see PRIVACY.md, ADR-008).
# Usage: check-privacy.sh [path/to/Zclack.app]   (builds Release if no path is given)
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
APP="${1:-$("$ROOT/Tools/ci/build-app.sh")}"
BIN="$APP/Contents/MacOS/Zclack"
FAIL=0
pass() { echo "PASS  $1"; }
fail() { echo "FAIL  $1"; FAIL=1; }

ENT="$(mktemp)"; trap 'rm -f "$ENT"' EXIT
codesign -d --entitlements - --xml "$APP" >"$ENT" 2>/dev/null || { fail "cannot read entitlements of $APP"; exit 1; }

value() { /usr/libexec/PlistBuddy -c "Print :$1" "$ENT" 2>/dev/null || true; }

[[ "$(value com.apple.security.app-sandbox)" == "true" ]] && pass "App Sandbox enabled" || fail "App Sandbox not enabled"
[[ "$(value com.apple.security.device.audio-input)" == "true" ]] && pass "audio input entitlement present" || fail "audio input entitlement missing"
for key in com.apple.security.network.client com.apple.security.network.server; do
  [[ -z "$(value "$key")" ]] && pass "no $key" || fail "$key present"
done
if grep -q "com.apple.security.temporary-exception" "$ENT"; then fail "temporary-exception entitlement present"; else pass "no temporary-exception entitlements"; fi

BAD_LIBS="$(otool -L "$BIN" | tail -n +2 | awk '{print $1}' | grep -vE '^(/System/Library/|/usr/lib/)' || true)"
[[ -z "$BAD_LIBS" ]] && pass "links only system libraries" || fail "non-system libraries linked: $BAD_LIBS"

if nm "$BIN" 2>/dev/null | grep -qi "whisperkit"; then fail "WhisperKit code linked into the app"; else pass "no WhisperKit code linked"; fi

grep -q "FluidOffline.enforce()" "$ROOT/App/Sources/AppBootstrap.swift" \
  && pass "FluidAudio offline mode enforced at launch" || fail "AppBootstrap does not call FluidOffline.enforce()"

exit $FAIL
