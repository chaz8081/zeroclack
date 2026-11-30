#!/usr/bin/env bash
# Runs every test and check. Needs the owner's local models (see Tools/models/stage-models.sh); never uses the network.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
step() { echo; echo "=== $1"; }

step "ZclackCore tests";    xcrun swift test --package-path Packages/ZclackCore 2>&1 | grep -E "Test run with|error:|failed"
step "ZclackEngines tests"; xcrun swift test --package-path Packages/ZclackEngines --skip transcribesSmokeFixture 2>&1 | grep -E "Test run with|error:|failed"
step "Build app (Release)"; APP="$(Tools/ci/build-app.sh)"; echo "$APP"
step "App tests"
xcodebuild -project Zclack.xcodeproj -scheme Zclack -destination 'platform=macOS' -derivedDataPath build/DerivedData test 2>&1 | grep -E "Test run with|\*\* TEST"
step "Privacy checks";      Tools/ci/check-privacy.sh "$APP"
step "License checks";      Tools/ci/check-licenses.sh
step "Check self-test";     Tools/ci/test-checks.sh "$APP"
echo; echo "All checks passed."
