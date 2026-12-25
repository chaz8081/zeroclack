#!/usr/bin/env bash
# Tests needs-mac-tests.sh in a throwaway repository. Needs only git.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
SCRIPT="$ROOT/Tools/ci/needs-mac-tests.sh"
WORK="$(mktemp -d /tmp/zclack-test-changes.XXXXXX)"; trap 'rm -rf "$WORK"' EXIT
FAIL=0
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@example.invalid
export GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@example.invalid
git init -q "$WORK"
cd "$WORK"

# commit <parent or ""> <change...>: prints a new commit on top of the parent. A change is a path to
# write, -path to delete, or from=to to move. Made with plumbing: nothing is signed and no hook runs.
commit() {
  local parent="$1" change; shift
  if [[ -n "$parent" ]]; then git read-tree "$parent"; else git read-tree --empty; fi
  for change in "$@"; do
    case "$change" in
      -*) git update-index --force-remove "${change#-}" ;;
      *=*) git update-index --add --cacheinfo "100644,$(git rev-parse "$parent:${change%=*}"),${change#*=}"
           git update-index --force-remove "${change%=*}" ;;
      *) git update-index --add --cacheinfo "100644,$(echo "$change $RANDOM$RANDOM" | git hash-object -w --stdin),$change" ;;
    esac
  done
  git commit-tree "$(git write-tree)" ${parent:+-p "$parent"} -m test
}
# expect <answer> <case> <arguments of needs-mac-tests.sh...>
expect() {
  local want="$1" name="$2" got; shift 2
  got="$("$SCRIPT" "$@" 2>"$WORK/reason")" || got="exit status $?"
  if [[ "$got" == "$want" ]]; then echo "PASS  $name"
  else echo "FAIL  $name: expected $want, got $got"; sed 's/^/      /' "$WORK/reason"; FAIL=1; fi
}
# pushed <answer> <change...>: one push with these changes on top of the first commit.
pushed() { local want="$1"; shift; expect "$want" "push of $*" push "$A" "$(commit "$A" "$@")"; }

A="$(commit "" App/Main.swift README.md PRIVACY.md docs/a.md docs/picture.png LICENSE)"
for doc in README.md App/notes.md docs/a.md docs/picture.png docs/new/b.txt LICENSE NOTICE \
  .github/dependabot.yml .github/workflows/lint.yml DECISIONS.md "docs/ü b.md"; do
  pushed false "$doc"
done
for code in App/Main.swift PRIVACY.md THIRD_PARTY_LICENSES.md Tools/ci/lint.sh .github/workflows/tests.yml \
  project.yml LICENSE.swift App/docs/a.swift; do
  pushed true "$code"
done
pushed true README.md App/Main.swift
pushed true -App/Main.swift
pushed true -PRIVACY.md
pushed true App/Main.swift=docs/Main.swift
pushed false docs/a.md=docs/c.md

B="$(commit "$A" README.md)"
C="$(commit "$B" App/Main.swift)"
expect true "a push of several commits counts all of them" push "$A" "$(commit "$C" docs/a.md)"
expect true "a push without changes" push "$A" "$A"
expect true "the first push of a branch" push 0000000000000000000000000000000000000000 "$B"
expect true "a base commit that is not here" push 1234567890123456789012345678901234567890 "$B"
expect true "a head commit that is not here" push "$A" 1234567890123456789012345678901234567890
expect true "no commits given" push
expect true "a force push" push "$B" "$(commit "$A" docs/a.md)"
expect true "a start by hand" workflow_dispatch "$A" "$B"
# A pull request: main has moved on with code since the branch left it.
expect false "a pull request with documents only" pull_request "$C" "$(commit "$A" docs/a.md)"
expect true "a pull request with code" pull_request "$B" "$(commit "$A" App/Main.swift)"
expect true "a pull request without a common commit" pull_request "$A" "$(commit "" docs/a.md)"
exit $FAIL
