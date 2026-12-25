#!/bin/bash
# Builds the history update's kill test (main.swift) with the app's own files and runs it in a
# temporary folder (ADR-030).
set -euo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
xcrun swiftc -O -swift-version 6 -o "$work/upgrade-kill" \
    "$root/App/Sources/History/HistoryEntry.swift" "$root/App/Sources/History/HistoryUpgrade.swift" \
    "$root/Tests/upgrade-kill/main.swift"
"$work/upgrade-kill" "$work/test" "$@"
