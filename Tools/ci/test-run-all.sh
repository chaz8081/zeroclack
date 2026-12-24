#!/usr/bin/env bash
# Tests that run-all.sh runs every part and fails when any one of them fails. Uses fakes: builds
# nothing and runs none of the real checks.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
WORK="$(mktemp -d /tmp/zclack-test-run-all.XXXXXX)"; trap 'rm -rf "$WORK"' EXIT
FAIL=0
PARTS=("ZclackCore tests" "ZclackEngines tests" "App tests" "Privacy checks" "License checks" "Lint" "Check self-test" "Installer tests")
SCRIPTS=(build-app.sh check-privacy.sh check-licenses.sh lint.sh test-checks.sh test-install.sh)

# fake <file> <exit status>
fake() { printf '#!/bin/bash\necho "Test run with fakes: %s $*"\nexit %s\n' "$(basename "$1")" "$2" >"$1"; chmod +x "$1"; }
# run [failing fake]: runs run-all.sh with every fake passing except that one.
run() {
  local f
  for f in "${SCRIPTS[@]}" swift xcodebuild; do fake "$WORK/$f" 0; done
  [[ -z "${1:-}" ]] || fake "$WORK/$1" 3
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
xcodebuild|App tests
check-privacy.sh|Privacy checks
check-licenses.sh|License checks
lint.sh|Lint
test-checks.sh|Check self-test
test-install.sh|Installer tests
LIST
check "a failed build stops the run" fails_build
core_runs_with() { ZCLACK_CORES="$1" run && says "swift test $2 --package-path Packages/ZclackCore"; }
check "the core tests run all at once on many cores" core_runs_with 8 --parallel
check "the core tests run one at a time on few cores" core_runs_with 3 --no-parallel
exit $FAIL
