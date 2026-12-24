#!/usr/bin/env bash
# Checks the source without building it: Swift rules, script syntax, stray whitespace, conflict
# markers and the links between the documents. Runs on macOS and on Linux, in seconds, without
# the network. Needs only Swift (swift-format is part of it), Python 3 and Git.
# Usage: lint.sh [root]   (default: this repository; the self-test passes a planted copy)
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "${1:-$HERE/../..}" && pwd)"
cd "$ROOT"
FAIL=0
fail() { echo "FAIL  $1"; FAIL=1; }
pass() { echo "PASS  $1"; }

# files <pattern...>: tracked and new files, without ignored and deleted ones.
files() {
  local f
  git ls-files --cached --others --exclude-standard -- "$@" | LC_ALL=C sort -u | while IFS= read -r f; do
    [[ ! -f "$f" ]] || printf '%s\n' "$f"
  done
}
list() { LIST=(); local f; while IFS= read -r f; do LIST+=("$f"); done < <(files "$@"); }

# Swift: the rules in .swift-format. Layout findings are left out: the code is laid out by hand.
if [[ "$(uname)" == Darwin ]]; then
  export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
  FORMAT=(xcrun swift format)
else
  FORMAT=(swift format)
fi
LAYOUT='\[(Indentation|LineLength|AddLines|RemoveLine|Spacing|TrailingComma|EndOfLineComment|TrailingWhitespace|SpacingCharacter)\]'
list '*.swift'
if [[ ${#LIST[@]} == 0 ]]; then
  fail "no Swift files found; nothing was checked"
elif ! found="$("${FORMAT[@]}" lint --parallel --configuration .swift-format "${LIST[@]}" 2>&1)"; then
  fail "swift format could not check the code"; printf '%s\n' "$found" | tail -5
else
  found="$(printf '%s\n' "$found" | grep -E ': (warning|error): ' | grep -vE "$LAYOUT" | LC_ALL=C sort -u || true)"
  if [[ -n "$found" ]]; then fail "Swift rules (.swift-format):"; printf '%s\n' "$found"
  else pass "Swift rules in ${#LIST[@]} files"; fi
fi

list '*.sh'
bad=0
for f in ${LIST[@]+"${LIST[@]}"}; do
  bash -n "$f" || { fail "script syntax: $f"; bad=1; }
  [[ -x "$f" ]] || { fail "script is not executable: $f"; bad=1; }
done
[[ $bad == 1 ]] || pass "syntax of ${#LIST[@]} scripts"

# search <what> <regex> <pattern...>
search() {
  local what="$1" regex="$2" found; shift 2
  list "$@"
  found="$(grep -nIE -- "$regex" /dev/null ${LIST[@]+"${LIST[@]}"} || true)"
  if [[ -n "$found" ]]; then fail "$what:"; printf '%s\n' "$found" | head -20; else pass "no $what"; fi
}
search "whitespace at the end of a line" '[[:blank:]]+$' '*.swift' '*.sh' '*.py' '*.yml' '*.json'
search "conflict markers" '^(<<<<<<<|>>>>>>>)( |$)' '*.swift' '*.sh' '*.py' '*.yml' '*.json' '*.md'

python3 -I "$HERE/check-docs.py" "$ROOT" || FAIL=1
exit $FAIL
