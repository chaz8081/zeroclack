#!/usr/bin/env bash
# Tests that run-all.sh runs every part and fails when any one of them fails. Uses fakes: builds
# nothing and runs none of the real checks.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
WORK="$(mktemp -d /tmp/zclack-test-run-all.XXXXXX)"; trap 'rm -rf "$WORK"' EXIT
FAIL=0
PARTS=("ZclackCore tests" "ZclackCore timing tests" "ZclackEngines tests" "App tests" "Privacy checks" "License checks" "Lint" "Check self-test" "Installer tests" "Release tests" "Test of the change filter")
SCRIPTS=(build-app.sh check-privacy.sh check-licenses.sh lint.sh test-checks.sh test-install.sh test-release.sh test-needs-mac-tests.sh)

# fake <file> <exit status>
fake() { printf '#!/bin/bash\necho "Test run with fakes: %s $*"\nexit %s\n' "$(basename "$1")" "$2" >"$1"; chmod +x "$1"; }
# tool <file> <exit status>: a fake that also logs when it starts and ends, and takes a moment, so that
# a part that should have waited for it shows in the log.
tool() {
  printf '#!/bin/bash\necho "start %s $*" >>"%s"\nsleep 0.3\necho "end %s $*" >>"%s"\necho "Test run with fakes: %s $*"\nexit %s\n' \
    "$(basename "$1")" "$WORK/log" "$(basename "$1")" "$WORK/log" "$(basename "$1")" "$2" >"$1"
  chmod +x "$1"
}
# run [failing fake]: runs run-all.sh with every fake passing except that one. "timing" fails only the
# fake swift that runs the timing tests.
run() {
  local f
  : >"$WORK/log"
  for f in "${SCRIPTS[@]}"; do fake "$WORK/$f" 0; done
  for f in swift xcodebuild; do tool "$WORK/$f" 0; done
  case "${1:-}" in
    '') ;;
    timing) printf '#!/bin/bash\necho "Test run with fakes: swift $*"\n[[ "$*" != *--filter* ]]\n' >"$WORK/swift" ;;
    swift | xcodebuild) tool "$WORK/$1" 3 ;;
    *) fake "$WORK/$1" 3 ;;
  esac
  ZCLACK_CI="$WORK" ZCLACK_SWIFT="$WORK/swift" ZCLACK_XCODEBUILD="$WORK/xcodebuild" \
    "$ROOT/Tools/ci/run-all.sh" >"$WORK/out" 2>&1
}
check() { local name="$1"; shift; if "$@"; then echo "PASS  $name"; else echo "FAIL  $name"; sed 's/^/      /' "$WORK/out"; FAIL=1; fi; }
says() { grep -qF -- "$1" "$WORK/out"; }
runs_every_part() { local p; for p in "${PARTS[@]}"; do says "=== $p" || return 1; done; }
fails_with() { ! run "$1" && says "Failed: $2" && ! says "All checks passed."; }

fails_build() { ! run build-app.sh && ! says "=== App tests" && ! says "All checks passed."; }

check "run-all passes when every part passes" run
check "it says so" says "All checks passed."
check "it runs every part" runs_every_part
check "it shows what each part printed" test "$(grep -c 'Test run with fakes' "$WORK/out")" == $((${#PARTS[@]} + 1))
while IFS='|' read -r script part; do
  check "a failure in $script fails the run" fails_with "$script" "$part"
  check "the other parts still run" runs_every_part
done <<'LIST'
swift|ZclackCore tests
swift|ZclackEngines tests
timing|ZclackCore timing tests
xcodebuild|App tests
check-privacy.sh|Privacy checks
check-licenses.sh|License checks
lint.sh|Lint
test-checks.sh|Check self-test
test-install.sh|Installer tests
test-release.sh|Release tests
test-needs-mac-tests.sh|Test of the change filter
LIST
check "a failed build stops the run" fails_build
core_runs_with() { ZCLACK_CORES="$1" run && says "swift test $2 --package-path Packages/ZclackCore --skip ZclackCoreTimingTests"; }
check "the core tests run all at once on many cores" core_runs_with 8 --parallel
check "the core tests run one at a time on few cores" core_runs_with 3 --no-parallel
timing_runs_with() { ZCLACK_CORES="$1" run && says "swift test --no-parallel --package-path Packages/ZclackCore --filter ZclackCoreTimingTests"; }
check "the timing tests run one at a time on many cores" timing_runs_with 8
check "the timing tests run one at a time on few cores" timing_runs_with 3
# The first four lines of the log: the core tests, then the timing tests, each ended before anything else started.
timing_runs_alone() {
  run && [[ "$(head -4 "$WORK/log" | sed -E 's/^(start|end) swift test .*--(skip|filter) .*/\1 \2/')" == $'start skip\nend skip\nstart filter\nend filter' ]]
}
check "the timing tests run alone, after the other core tests and before anything else compiles" timing_runs_alone
exit $FAIL
