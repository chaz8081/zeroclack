#!/usr/bin/env bash
# Stages the verified models, then builds Zclack.app (Release) into build/DerivedData.noindex. Prints the .app path.
# (.noindex keeps Spotlight from offering build copies next to the installed zclack.)
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
LOG="$(mktemp /tmp/zclack-build.XXXXXX)"
# Optional stable identity ("Signing certificate" in docs/user-guide/install.md); default is ad-hoc ("-").
SIGN_ARGS=()
if [[ -n "${ZCLACK_SIGN_IDENTITY:-}" ]]; then SIGN_ARGS=(CODE_SIGN_IDENTITY="$ZCLACK_SIGN_IDENTITY"); fi
"$ROOT/Tools/models/stage-models.sh" >&2
xcodegen generate --quiet
# About shows which build is installed: the number of commits it was built from, and the last
# one's date. Both come from Git, so the same commit gives the same app.
BUILD_NUMBER="$(git -C "$ROOT" rev-list --count HEAD)"
SOURCE_DATE="$(git -C "$ROOT" log -1 --format=%cs)"
if ! xcodebuild -project Zclack.xcodeproj -scheme Zclack -configuration Release \
  -destination 'platform=macOS' -derivedDataPath build/DerivedData.noindex build CURRENT_PROJECT_VERSION="$BUILD_NUMBER" ZCLACK_SOURCE_DATE="$SOURCE_DATE" ${SIGN_ARGS[@]+"${SIGN_ARGS[@]}"} >"$LOG" 2>&1; then
  tail -30 "$LOG" >&2
  echo "build-app.sh: xcodebuild failed; full log: $LOG" >&2
  exit 1
fi
rm -f "$LOG"
echo "$ROOT/build/DerivedData.noindex/Build/Products/Release/Zclack.app"
