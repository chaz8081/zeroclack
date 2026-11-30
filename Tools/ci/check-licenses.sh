#!/usr/bin/env bash
# Every package in every Package.resolved must have a row in THIRD_PARTY_LICENSES.md
# whose Source URL names the same repository.
# Usage: check-licenses.sh [licenses-file]
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
LICENSES="${1:-$ROOT/THIRD_PARTY_LICENSES.md}"
RESOLVED=$(find "$ROOT/Packages" "$ROOT/Tools" "$ROOT/Zclack.xcodeproj" -name Package.resolved \
  -not -path "*/.build/*" -not -path "*/build/*" 2>/dev/null | sort)
python3 -I - "$LICENSES" $RESOLVED <<'PY'
import json, re, sys
licenses = open(sys.argv[1], encoding="utf-8").read().lower()
missing, seen = [], set()
for path in sys.argv[2:]:
    for pin in json.load(open(path)).get("pins", []):
        url = pin.get("location", "").lower().removesuffix(".git").rstrip("/")
        repo = "/".join(url.split("/")[-2:])          # owner/name
        if repo in seen:
            continue
        seen.add(repo)
        if repo in licenses:
            print(f"PASS  {repo} ({pin.get('identity')})")
        else:
            missing.append(repo)
            print(f"FAIL  {repo} ({pin.get('identity')}) not in THIRD_PARTY_LICENSES.md (from {path})")
sys.exit(1 if missing else 0)
PY
