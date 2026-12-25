#!/bin/bash
# Builds the draft's kill test (main.swift) with the app's own files and runs it in a temporary
# folder: the test, then the control that writes in place and must fail.
set -euo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
xcrun swiftc -O -swift-version 6 -o "$work/draft-kill" \
    "$root/App/Sources/Dictation/DraftDisk.swift" "$root/App/Sources/Dictation/DraftRules.swift" \
    "$root/Tests/draft-kill/main.swift"
"$work/draft-kill" "$work/test" "${1:-500}"
echo "--- control: writing over the file"
if "$work/draft-kill" "$work/control" "${1:-500}" in-place; then
    echo "The control passed: the test can't see a damaged draft." >&2
    exit 1
fi
echo "The control failed, as it should."
