#!/usr/bin/env bash
# Tests Tools/release.sh in a temporary repository, with fakes for the build, the checks, the
# signing and everything of Apple's. Uses no network, and fakes stand in for every command that
# could publish: any call to one of them fails the test.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
RELEASE="${ZCLACK_RELEASE_SCRIPT:-$ROOT/Tools/release.sh}"
WORK="$(mktemp -d /tmp/zclack-releasetest.XXXXXX)"
trap 'rm -rf "${WORK:?}"' EXIT
FAIL=0
pass() { echo "PASS  $1"; }
fail() { echo "FAIL  $1"; sed 's/^/      /' "$WORK/out"; FAIL=1; }
check() { local name="$1"; shift; if "$@"; then pass "$name"; else fail "$name"; fi; }

# The temporary repository ignores this Mac's Git settings, hooks included.
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@invalid GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@invalid
unset ZCLACK_RELEASE_IDENTITY ZCLACK_NOTARY_PROFILE
export CALLS="$WORK/calls"
REPO="$WORK/repo"
REAL_GIT="$(command -v git)"

# fake <path>: writes a script from stdin that first records its call.
fake() {
  { printf '#!/usr/bin/env bash\necho "%s $*" >>"$CALLS"\n' "$(basename "$1")"; cat; } >"$1"
  chmod +x "$1"
}
mkdir -p "$WORK/bin" "$REPO/Tools/ci" "$REPO/App"
# Git works as usual, except that what writes a tag or reaches a remote is recorded and refused.
cat >"$WORK/bin/git" <<SH
#!/usr/bin/env bash
case "\$1" in
  push | tag | fetch | pull | ls-remote | remote) echo "PUBLISH git \$*" >>"\$CALLS"; exit 1 ;;
esac
exec "$REAL_GIT" "\$@"
SH
chmod +x "$WORK/bin/git"
for tool in gh curl brew; do
  fake "$WORK/bin/$tool" <<<"echo \"PUBLISH $tool \$*\" >>\"\$CALLS\"; exit 1"
done
fake "$WORK/bin/security" <<'SH'
[[ -z "${FAKE_NO_CERT:-}" ]] || { echo '     0 valid identities found'; exit 0; }
echo '  1) 1111111111111111111111111111111111111111 "zclack Local Signing"'
echo '  2) 2222222222222222222222222222222222222222 "Developer ID Application: Test (TEAM000000)"'
[[ -z "${FAKE_TWO_CERTS:-}" ]] ||
  echo '  3) 3333333333333333333333333333333333333333 "Developer ID Application: Other (TEAM111111)"'
SH
fake "$WORK/bin/codesign" <<<'exit "${FAKE_CODESIGN:-0}"'
fake "$WORK/bin/spctl" <<<'exit "${FAKE_SPCTL:-0}"'
fake "$WORK/bin/xcrun" <<'SH'
case "$1 $2" in
  "notarytool history") exit "${FAKE_PROFILE:-0}" ;;
  "notarytool submit") printf '  id: 00000000-test\n  status: %s\n' "${FAKE_STATUS:-Accepted}"; exit "${FAKE_SUBMIT:-0}" ;;
  "stapler staple") exit "${FAKE_STAPLE:-0}" ;;
  *) exit 64 ;;
esac
SH

cp "$RELEASE" "$REPO/Tools/release.sh"
fake "$REPO/Tools/ci/build-app.sh" <<'SH'
echo "identity for the build: '${ZCLACK_SIGN_IDENTITY:-}'" >>"$CALLS"
[[ -z "${FAKE_BUILD:-}" ]] || exit 1
[[ -z "${FAKE_BUILD_EDITS:-}" ]] || echo edited >>project.yml
[[ -z "${FAKE_BUILD_ADDS:-}" ]] || touch added.swift
app="$PWD/build/built/Zclack.app"
mkdir -p "$app/Contents/MacOS"
echo fake >"$app/Contents/MacOS/Zclack"
echo "$app"
SH
fake "$REPO/Tools/ci/check-privacy.sh" <<<'[[ -d "$1" ]] && exit "${FAKE_PRIVACY:-0}"'
fake "$REPO/Tools/verify-app.sh" <<<'[[ -f "$1/Contents/MacOS/Zclack" ]] && exit "${FAKE_VERIFY:-0}"'
printf 'settings:\n  MARKETING_VERSION: 1.2.3\n' >"$REPO/project.yml"
echo entitlements >"$REPO/App/Zclack.entitlements"
printf 'build/\n' >"$REPO/.gitignore"
cat >"$REPO/CHANGELOG.md" <<'MD'
# Changelog

## [Unreleased]

## [1.2.3] - 2026-01-02

### Fixed

- The thing that was broken.

## [1.2.2] - 2026-01-01

- Older.
MD
git -C "$REPO" init -q -b main
git -C "$REPO" add -A
git -C "$REPO" commit -qm start
git init -q --bare "$WORK/origin.git"
git -C "$REPO" remote add origin "$WORK/origin.git"
git -C "$REPO" push -q origin main
COMMIT="$(git -C "$REPO" rev-parse HEAD)"
# Every branch and tag, here and on the remote: a release run must leave them as they are.
refs() { git -C "$REPO" for-each-ref; git -C "$WORK/origin.git" for-each-ref; }
remember() { refs >"$WORK/refs"; }
remember

# run <answer> <args...>: a release with the fakes ahead on PATH.
run() {
  local answer="$1"; shift
  : >"$CALLS"
  echo "$answer" | PATH="$WORK/bin:$PATH" "$REPO/Tools/release.sh" "$@" >"$WORK/out" 2>&1
}
called() { grep -q -- "$1" "$CALLS"; }
said() { grep -qF -- "$1" "$WORK/out"; }
nothing_published() { ! grep -q PUBLISH "$CALLS" && refs | cmp -s - "$WORK/refs"; }
nothing_to_publish() { ! ls "$REPO"/build/release/{*.zip,*.sha256,zclack.rb} >/dev/null 2>&1; }
# refuses <name> <message> <sent: yes|no>: the run stops with that message, and publishes nothing.
refuses() {
  local name="$1" message="$2" sent="$3" got=0 was=no
  run "${ANSWER-y}" || got=$?
  ! called "notarytool submit" || was=yes
  if [[ $got == 1 && $was == "$sent" ]] && said "$message" && nothing_published && nothing_to_publish; then
    pass "refuses $name"
  else
    fail "refuses $name (exit $got, sent to Apple: $was)"
  fi
}
restore() { git -C "$REPO" reset -q --hard "$COMMIT"; git -C "$REPO" clean -qfd; }

# The repository.
echo change >>"$REPO/project.yml"
refuses "a changed file" "the working tree is not clean" no
restore
touch "$REPO/new-file"
refuses "a file Git does not know" "the working tree is not clean" no
restore
git -C "$REPO" config status.showUntrackedFiles no
touch "$REPO/new-file"
refuses "an unknown file Git is set not to show" "the working tree is not clean" no
restore
FAKE_BUILD_ADDS=1 refuses "a file Git is set not to show, added during the build" "changed during the build" yes
restore
git -C "$REPO" config --unset status.showUntrackedFiles
git -C "$REPO" switch -qc other
remember
refuses "another branch than main" "git switch main" no
git -C "$REPO" switch -q main
git -C "$REPO" branch -qd other
remember

# committed <name> <message>: the same, for a change that is committed and then undone.
committed() {
  git -C "$REPO" commit -qam change
  remember
  refuses "$1" "$2" no
  restore
  remember
}
sed -i '' 's/1\.2\.3$/next/' "$REPO/project.yml"
committed "a version that is not a number" "Set MARKETING_VERSION"
sed -i '' 's/## \[1\.2\.3\]/## [1.2.30]/' "$REPO/CHANGELOG.md"
committed "a version without a changelog section" "CHANGELOG.md says nothing about 1.2.3"
printf '# Changelog\n\n## [1.2.3] - 2026-01-02\n\n## [1.2.2]\n\n- Older.\n' >"$REPO/CHANGELOG.md"
committed "an empty changelog section" "CHANGELOG.md says nothing about 1.2.3"
git -C "$REPO" rm -q CHANGELOG.md
committed "a missing changelog" "CHANGELOG.md says nothing about 1.2.3"
git -C "$REPO" rm -q Tools/verify-app.sh
committed "a missing verify-app.sh" "Tools/verify-app.sh is missing"
git -C "$REPO" tag v1.2.3
remember
refuses "a version that is tagged" "v1.2.3 is already tagged" no
git -C "$REPO" tag -d v1.2.3 >/dev/null
remember

# The certificate, the profile, the build and the checks.
FAKE_NO_CERT=1 refuses "a Mac without a Developer ID certificate" "Create it as docs/release.md" no
FAKE_TWO_CERTS=1 refuses "two Developer ID certificates" "Set ZCLACK_RELEASE_IDENTITY" no
FAKE_PROFILE=1 refuses "a notary profile that does not work" "notarytool store-credentials zclack" no
FAKE_BUILD=1 refuses "a failed build" "the build failed" no
FAKE_CODESIGN=1 refuses "a failed signature" "could not sign the app" no
FAKE_PRIVACY=1 refuses "failed privacy checks" "the privacy checks failed" no
ANSWER="" refuses "to send without a yes" "Nothing was sent" no
ANSWER=n refuses "to send after a no" "Nothing was sent" no
FAKE_SUBMIT=1 refuses "a failed upload" "Apple did not accept" yes
FAKE_STATUS=Invalid refuses "an app Apple rejects, though notarytool exits with 0" "Apple did not accept" yes
FAKE_STAPLE=1 refuses "a ticket that can't be stapled" "could not staple" yes
FAKE_SPCTL=3 refuses "an app Gatekeeper rejects" "Gatekeeper rejects" yes
FAKE_VERIFY=1 refuses "a packed app that fails verify-app.sh" "rejects the packed app" yes
FAKE_BUILD_EDITS=1 refuses "source code that changed during the build" "changed during the build" yes
restore

got=0; run y --publish || got=$?
check "refuses an unknown option" test "$got" = 2

# A release that goes through.
DIST="$REPO/build/release"
check "a release goes through" run y
cp "$WORK/out" "$WORK/released" # the checks below write over it
check "tags, pushes and publishes nothing" nothing_published
check "builds without the release certificate" called "identity for the build: ''"
check "signs with Developer ID, hardened runtime, timestamp and entitlements" \
  called "codesign --force --sign 2222222222222222222222222222222222222222 --options runtime --timestamp --entitlements App/Zclack.entitlements"
check "sends it to Apple once" test "$(grep -c 'notarytool submit' "$CALLS")" = 1
check "staples and asks Gatekeeper" eval 'called "stapler staple" && called "spctl --assess"'
check "runs verify-app.sh on the unpacked app" called "verify-app.sh /tmp/zclack-release\..*/unpacked/Zclack.app"
check "writes a SHA-256 file that matches" eval '(cd "$DIST" && shasum -a 256 -c Zclack-1.2.3.zip.sha256) >"$WORK/out" 2>&1'
check "takes the notes from that version's section" \
  eval 'printf "### Fixed\n\n- The thing that was broken.\n" | diff - "$DIST/notes.md" >"$WORK/out"'
check "writes a cask with that version and SHA-256" eval 'grep -q "version \"1.2.3\"" "$DIST/zclack.rb" &&
  grep -q "sha256 \"$(cut -d" " -f1 "$DIST/Zclack-1.2.3.zip.sha256")\"" "$DIST/zclack.rb"'
check "writes a cask that is valid Ruby" eval '/usr/bin/ruby -c "$DIST/zclack.rb" >"$WORK/out" 2>&1'
check "leaves no second copy of the app" test ! -e "$DIST/Zclack.app"
check "prints the commands to tag the built commit and publish" \
  eval 'cp "$WORK/released" "$WORK/out" && said "git tag -a v1.2.3 $COMMIT" && said "git push origin v1.2.3" && said "gh release create v1.2.3"'

# A dry run: from a branch, without a changelog or verify-app.sh.
rm -rf "${DIST:?}"
git -C "$REPO" switch -qc other
rm "${REPO:?}/CHANGELOG.md" "${REPO:?}/Tools/verify-app.sh"
remember
check "a dry run goes through where a release would not" run "" --dry-run
check "says what a release would refuse" said "A release would stop here"
check "asks nothing of Apple or the keychain" eval '! grep -qE "^(xcrun|security|spctl) " "$CALLS"'
check "signs ad hoc, without a timestamp" called "codesign --force --sign - --options runtime --timestamp=none"
check "keeps its files apart from a release's" eval \
  'test -f "$REPO/build/release-dry-run/Zclack-1.2.3-dry-run.zip" && nothing_to_publish'
check "tags, pushes and publishes nothing in a dry run" nothing_published
got=0; FAKE_PRIVACY=1 run "" --dry-run || got=$?
check "stops a dry run when the privacy checks fail" test "$got" = 1

exit $FAIL
