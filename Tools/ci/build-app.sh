#!/usr/bin/env bash
# Stages the verified models, then builds Zclack.app (Release) into build/DerivedData. Prints the .app path.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
LOG="$(mktemp /tmp/zclack-build.XXXXXX)"
"$ROOT/Tools/models/stage-models.sh" >&2
xcodegen generate --quiet
if ! xcodebuild -project Zclack.xcodeproj -scheme Zclack -configuration Release \
  -destination 'platform=macOS' -derivedDataPath build/DerivedData build >"$LOG" 2>&1; then
  tail -30 "$LOG" >&2
  echo "build-app.sh: xcodebuild failed; full log: $LOG" >&2
  exit 1
fi
rm -f "$LOG"
echo "$ROOT/build/DerivedData/Build/Products/Release/Zclack.app"
