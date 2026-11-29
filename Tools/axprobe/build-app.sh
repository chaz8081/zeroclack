#!/usr/bin/env bash
# Builds an ad-hoc signed AXProbe app bundle, sandboxed or not, for local testing only.
set -euo pipefail
MODE="${1:-}"
HERE="$(cd "$(dirname "$0")" && pwd)"
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer

case "$MODE" in
  --sandbox)    NAME=AXProbe-Sandboxed;   BUNDLE_ID=dev.zclack.axprobe.sandboxed;   ENT="$HERE/sandboxed.entitlements" ;;
  --no-sandbox) NAME=AXProbe-Unsandboxed; BUNDLE_ID=dev.zclack.axprobe.unsandboxed; ENT="$HERE/unsandboxed.entitlements" ;;
  *) echo "usage: $0 --sandbox|--no-sandbox" >&2; exit 2 ;;
esac

xcrun swift build --package-path "$HERE" -c release
APP="$HERE/build/$NAME.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp "$HERE/.build/release/axprobe" "$APP/Contents/MacOS/$NAME"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
  <key>CFBundleExecutable</key><string>$NAME</string>
  <key>CFBundleName</key><string>$NAME</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>LSMinimumSystemVersion</key><string>26.0</string>
  <key>LSUIElement</key><true/>
</dict>
</plist>
PLIST
codesign --force --sign - --options runtime --entitlements "$ENT" "$APP"
codesign -d --entitlements - "$APP"
echo "Built $APP"
