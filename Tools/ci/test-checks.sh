#!/usr/bin/env bash
# Shows each check fails on a deliberate violation, so a passing run means something.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
APP="$("$ROOT/Tools/ci/build-app.sh")"
WORK="$(mktemp -d /tmp/zclack-checks.XXXXXX)"; trap 'rm -rf "$WORK"' EXIT
FAIL=0
expect_fail() { if "${@:2}" >"$WORK/out" 2>&1; then echo "FAIL  check did not catch: $1"; cat "$WORK/out"; FAIL=1; else echo "PASS  caught: $1"; fi; }

# Copies the app, applies a PlistBuddy edit to its entitlements, and re-signs the copy.
resign_with() {  # resign_with <name> <PlistBuddy command>
  cp -R "$APP" "$WORK/$1.app"
  cp "$ROOT/App/Zclack.entitlements" "$WORK/$1.entitlements"
  /usr/libexec/PlistBuddy -c "$2" "$WORK/$1.entitlements"
  codesign --force --sign - --options runtime --entitlements "$WORK/$1.entitlements" "$WORK/$1.app" 2>/dev/null
}

# 1. Network entitlement added.
resign_with Net "Add :com.apple.security.network.client bool true"
expect_fail "network.client entitlement" "$ROOT/Tools/ci/check-privacy.sh" "$WORK/Net.app"

# 2. Sandbox removed.
resign_with NoSandbox "Delete :com.apple.security.app-sandbox"
expect_fail "sandbox removed" "$ROOT/Tools/ci/check-privacy.sh" "$WORK/NoSandbox.app"

# 3. A resolved package missing from the license register.
grep -vi "fluidinference/fluidaudio" "$ROOT/THIRD_PARTY_LICENSES.md" >"$WORK/licenses.md"
expect_fail "unlisted package" "$ROOT/Tools/ci/check-licenses.sh" "$WORK/licenses.md"

# 4. The unmodified app passes.
if "$ROOT/Tools/ci/check-privacy.sh" "$APP" >"$WORK/out" 2>&1; then echo "PASS  clean app passes"; else echo "FAIL  clean app failed"; cat "$WORK/out"; FAIL=1; fi

exit $FAIL
