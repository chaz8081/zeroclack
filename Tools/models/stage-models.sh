#!/usr/bin/env bash
# Stages the bundled speech models (Parakeet TDT 0.6B v3, Silero VAD) into
# build/ModelsStaging/Models, which project.yml copies into Zclack.app/Contents/Resources/Models.
# Every file is checked against Tools/models/models.sha256 before and after copying. Nothing is
# downloaded: the source is a local folder fetched once with the dev-only
# `zclack-spike fetch-models`.
# Usage: stage-models.sh [--write-manifest] [source-root]
#   source-root: the folder containing Models/ (default: $ZCLACK_MODELS, else
#   ~/Library/Application Support/zclack-spike). --write-manifest regenerates the manifest from
#   the source first (only when deliberately changing the bundled models; review the diff).
#   ZCLACK_STAGING_DIR overrides the staging folder (default build/ModelsStaging; used by self-tests).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
MANIFEST="$ROOT/Tools/models/models.sha256"
DEST="${ZCLACK_STAGING_DIR:-$ROOT/build/ModelsStaging}"
WRITE=0
if [[ "${1:-}" == "--write-manifest" ]]; then WRITE=1; shift; fi
SRC="${1:-${ZCLACK_MODELS:-$HOME/Library/Application Support/zclack-spike}}"
MODEL_DIRS=(Models/parakeet-tdt-0.6b-v3 Models/silero-vad)

die() { echo "stage-models.sh: $1" >&2; exit 1; }
for d in "${MODEL_DIRS[@]}"; do
  [[ -d "$SRC/$d" ]] || die "missing $SRC/$d (fetch once with: xcrun swift run --package-path Tools/spike zclack-spike fetch-models)"
done
SRC="$(cd "$SRC" && pwd)"

# Regular files under the model folders, relative to $1, sorted; download caches excluded.
list_files() { (cd "$1" && find -L "${MODEL_DIRS[@]}" -type f ! -path '*/.cache/*' ! -name '.DS_Store' | LC_ALL=C sort); }
# Everything under $1/Models that is not a directory (dotfiles, symlinks included), sorted.
list_staged() { (cd "$1" && find Models ! -type d | LC_ALL=C sort); }
manifest_files() { awk '{print $2}' "$MANIFEST" | LC_ALL=C sort; }

# verify <root> [list function]: exactly the manifest's files, each with its recorded hash.
verify() {
  local lister="${2:-list_files}"
  [[ "$($lister "$1")" == "$(manifest_files)" ]] || {
    diff <(manifest_files) <($lister "$1") >&2 || true
    die "files in $1 differ from $MANIFEST"
  }
  (cd "$1" && shasum -a 256 -c --quiet "$MANIFEST") >&2 || die "hash mismatch in $1"
}

if [[ $WRITE == 1 ]]; then
  list_files "$SRC" | while IFS= read -r f; do (cd "$SRC" && shasum -a 256 "$f"); done >"$MANIFEST.tmp" \
    || { rm -f "$MANIFEST.tmp"; die "cannot write manifest"; }
  mv "$MANIFEST.tmp" "$MANIFEST"
  echo "wrote $(wc -l <"$MANIFEST" | tr -d ' ') entries to $MANIFEST" >&2
fi
[[ -s "$MANIFEST" ]] || die "manifest missing or empty: $MANIFEST"

verify "$SRC"
# Drop anything staged earlier that is not a manifest model folder (stale models would be bundled).
if [[ -d "$DEST/Models" ]]; then
  keep=" ${MODEL_DIRS[*]} "
  for e in "$DEST/Models"/* "$DEST/Models"/.[!.]* "$DEST/Models"/..?*; do
    [[ -e "$e" || -L "$e" ]] || continue
    [[ "$keep" == *" Models/${e##*/} "* ]] || rm -rf "$e"
  done
fi
for d in "${MODEL_DIRS[@]}"; do
  mkdir -p "$DEST/$d"
  rsync -aL --delete --delete-excluded --exclude '.cache' --exclude '.DS_Store' "$SRC/$d/" "$DEST/$d/"
done
# Model files are data: no executable bits (check-privacy.sh rejects executable files).
find "$DEST/Models" -type f -exec chmod 644 {} +
find "$DEST/Models" -type d -exec chmod 755 {} +
verify "$DEST" list_staged
echo "staged $(manifest_files | wc -l | tr -d ' ') model files in $DEST/Models" >&2
