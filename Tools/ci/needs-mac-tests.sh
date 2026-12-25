#!/usr/bin/env bash
# Says whether a change needs the tests on the Mac: prints "true" or "false", and the reason to stderr.
# Only a change to documents alone does not. When in doubt, it prints "true".
# Usage: needs-mac-tests.sh <event> [<base commit> <head commit>]
#   pull_request: what the branch changed since it left the base.
#   push: what changed between the commit before the push and the one after it.
#   Any other event (workflow_dispatch) always needs the tests.
# Run it in the repository, with the history of both commits.
set -euo pipefail
event="${1:-}" base="${2:-}" head="${3:-}"

answer() { echo "$2" >&2; echo "$1"; exit 0; }
have() { [[ -n "$1" ]] && git cat-file -e "$1^{commit}" 2>/dev/null; }

[[ "$event" == pull_request || "$event" == push ]] || answer true "Event '$event': the tests run."
# The first push of a branch has zeros for a base; after a force push the base can be gone.
have "$base" && have "$head" || answer true "Base or head commit is missing: the tests run."
if [[ "$event" == pull_request ]]; then
  range=("$base...$head")
else
  git merge-base --is-ancestor "$base" "$head" || answer true "The push rewrote history: the tests run."
  range=("$base" "$head")
fi

list="$(mktemp /tmp/zclack-changes.XXXXXX)"; trap 'rm -f "$list"' EXIT
# --no-renames: code that moves into docs/ has to show under its old name too.
git diff --name-only --no-renames -z "${range[@]}" >"$list" || answer true "Cannot compare the commits: the tests run."
[[ -s "$list" ]] || answer true "No changed files found: the tests run."

while IFS= read -r -d '' file; do
  case "$file" in
    # Part of the app, so they count.
    PRIVACY.md | THIRD_PARTY_LICENSES.md) answer true "$file is part of the app: the tests run." ;;
    *.md | docs/* | LICENSE | NOTICE | .github/dependabot.yml | .github/workflows/lint.yml) ;;
    *) answer true "$file changed: the tests run." ;;
  esac
done <"$list"
answer false "Only documents changed: the tests on the Mac are skipped."
