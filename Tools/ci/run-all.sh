#!/usr/bin/env bash
# Runs every test and check. Needs the owner's local models (see Tools/models/stage-models.sh); never uses the network.
# Parts that don't depend on each other run at the same time; each part's output is printed whole.
# Overrides, for test-run-all.sh: ZCLACK_CI (the folder with the other scripts), ZCLACK_SWIFT, ZCLACK_XCODEBUILD,
# ZCLACK_CORES (how many cores this machine has).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
CI="${ZCLACK_CI:-Tools/ci}"
SWIFT="${ZCLACK_SWIFT:-xcrun swift}"
XCODEBUILD="${ZCLACK_XCODEBUILD:-xcodebuild}"
OUT="$(mktemp -d /tmp/zclack-run-all.XXXXXX)"
trap 'rm -rf "$OUT"' EXIT
trap 'kill $(jobs -p) 2>/dev/null; exit 130' HUP INT TERM

# Failure lines only (plus the summary and "↳", the values a failure measured): a passing test whose name
# contains "failed" stays quiet.
FAILURES='Test run with|^error:|: error:|✘|↳ [a-z]| failed after |Test Case .* failed \('

# The core's tests follow deadlines in real time. All at once, they starve each other on a machine with few
# cores (GitHub's has 3), so there they run one at a time: slower, but each one gets the time it expects.
# Tests whose result depends on how fast or how busy the Mac is are a target of their own (TIMING). They
# run after the others, alone and one at a time on every Mac.
CORE_ORDER=--parallel
[[ "${ZCLACK_CORES:-$(sysctl -n hw.ncpu)}" -ge 8 ]] || CORE_ORDER=--no-parallel

TIMING=ZclackCoreTimingTests
core() { $SWIFT test "$CORE_ORDER" --package-path Packages/ZclackCore --skip "$TIMING" 2>&1 | grep -E "$FAILURES"; }
timing() { $SWIFT test --no-parallel --package-path Packages/ZclackCore --filter "$TIMING" 2>&1 | grep -E "$FAILURES"; }
engines() { $SWIFT test --package-path Packages/ZclackEngines --skip transcribesSmokeFixture 2>&1 | grep -E "$FAILURES"; }
app_tests() {
  $XCODEBUILD -project Zclack.xcodeproj -scheme Zclack -destination 'platform=macOS' \
    -derivedDataPath build/TestDerivedData.noindex test 2>&1 | grep -E "$FAILURES|\*\* TEST"
}
installer() { "$CI/test-install.sh" 2>/dev/null; }
releaser() { "$CI/test-release.sh" 2>/dev/null; }

NAMES=()
PIDS=()
# part <name> <command...>: starts it in the background.
part() {
  local name="$1"; shift
  NAMES+=("$name")
  "$@" >"$OUT/${#NAMES[@]}" 2>&1 &
  PIDS+=($!)
}
# Waits until the last started part has ended. Its status is still read by finish_parts.
let_it_end() { while kill -0 "${PIDS[${#PIDS[@]}-1]}" 2>/dev/null; do sleep 0.1; done; }
# Waits for every part, in order, and prints it. A failed part does not hide the others.
FAILED=()
finish_parts() {
  local i status
  for ((i = 0; i < ${#PIDS[@]}; i++)); do
    status=0; wait "${PIDS[i]}" || status=$?
    echo; echo "=== ${NAMES[i]}"; cat "$OUT/$((i + 1))"
    [[ $status == 0 ]] || { echo "FAILED: ${NAMES[i]} (exit status $status)"; FAILED+=("${NAMES[i]}"); }
  done
}

# First, alone: it writes the Xcode project and the staged models that the app tests and checks read.
echo "=== Build app (Release)"
APP="$("$CI/build-app.sh")"
echo "$APP"

# These follow deadlines in real time, so nothing may compile next to them.
part "ZclackCore tests" core
let_it_end
part "ZclackCore timing tests" timing
let_it_end
part "ZclackEngines tests" engines
part "App tests" app_tests
part "Privacy checks" "$CI/check-privacy.sh" "$APP"
part "License checks" "$CI/check-licenses.sh"
part "Lint" "$CI/lint.sh"
part "Check self-test" "$CI/test-checks.sh" "$APP"
part "Installer tests" installer
part "Release tests" releaser
part "Test of the change filter" "$CI/test-needs-mac-tests.sh"
[[ -n "${ZCLACK_CI:-}" ]] || part "Test of this script" "$CI/test-run-all.sh"
finish_parts

echo
if [[ ${#FAILED[@]} -gt 0 ]]; then
  printf 'Failed: %s\n' "${FAILED[@]}"
  exit 1
fi
echo "All checks passed."
