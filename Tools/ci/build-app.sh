#!/usr/bin/env bash
# Builds Zclack.app (Release, ad-hoc signed) into build/DerivedData. Prints the .app path.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
xcodegen generate --quiet
xcodebuild -project Zclack.xcodeproj -scheme Zclack -configuration Release \
  -destination 'platform=macOS' -derivedDataPath build/DerivedData build >/tmp/zclack-build.log 2>&1 \
  || { tail -30 /tmp/zclack-build.log; exit 1; }
echo "$ROOT/build/DerivedData/Build/Products/Release/Zclack.app"
