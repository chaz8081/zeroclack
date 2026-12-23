#!/usr/bin/env bash
# Draws the app's screens (light and dark) into build/screens for a visual check.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"; cd "$ROOT"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
RESULT="$ROOT/build/screens.xcresult"; OUT="$ROOT/build/screens"
rm -rf "$RESULT" "$OUT"
xcodegen generate --quiet
TEST_RUNNER_ZCLACK_RENDER=1 xcodebuild -project Zclack.xcodeproj -scheme Zclack -destination 'platform=macOS' \
  -derivedDataPath build/TestDerivedData.noindex -resultBundlePath "$RESULT" -only-testing:ZclackTests/RenderTests test \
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
if ! compgen -G "$OUT/*.png" >/dev/null; then echo "No screens were written." >&2; exit 1; fi
ls "$OUT"
