#!/usr/bin/env bash
# DEV ONLY: fetches LibriSpeech test-clean (CC-BY-4.0, ~350 MB) and keeps N utterances.
# Output goes to Tests/fixtures/librispeech (gitignored). Never committed, never shipped.
set -euo pipefail
REPO_ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
OUT="$REPO_ROOT/Tests/fixtures/librispeech"
COUNT="${1:-50}"
WORK="$(mktemp -d /tmp/zclack-librispeech.XXXXXX)"
trap 'rm -rf "$WORK"' EXIT

curl -fL --retry 3 -o "$WORK/test-clean.tar.gz" https://www.openslr.org/resources/12/test-clean.tar.gz
mkdir -p "$WORK/extract" "$OUT"
tar -xzf "$WORK/test-clean.tar.gz" -C "$WORK/extract"
python3 -I "$REPO_ROOT/Tools/spike/scripts/make_librispeech_manifest.py" \
  "$WORK/extract/LibriSpeech/test-clean" "$OUT" "$COUNT"
