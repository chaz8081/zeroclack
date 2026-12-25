#!/usr/bin/env bash
# Prepares a release of zclack: builds, signs with Developer ID, checks, has Apple notarize it,
# and writes the files to publish into build/release. It never tags, pushes or publishes: it prints
# the commands for that. docs/release.md says what to do once and for each release.
# Usage: release.sh [--dry-run]
#   --dry-run  an ad-hoc signature and nothing from Apple; writes into build/release-dry-run.
# ZCLACK_RELEASE_IDENTITY picks a certificate if there are several. ZCLACK_NOTARY_PROFILE names
# the notarytool keychain profile (default: zclack).
# Tested with fakes by Tools/ci/test-release.sh. It has never run against Apple's service.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
PROFILE="${ZCLACK_NOTARY_PROFILE:-zclack}"
REPO="chaz8081/zeroclack"

DRY=no
case "${1:-}" in
  "") ;;
  --dry-run) DRY=yes ;;
  *) echo "Usage: release.sh [--dry-run]" >&2; exit 2 ;;
esac

say() { echo "==> $1"; }
die() { echo "release.sh: $1" >&2; exit 1; }
# need <message>: for what a release requires of the repository. A dry run only says so.
need() {
  [[ $DRY == yes ]] || die "$1"
  echo "Dry run, so going on. A release would stop here: $1"
}

# notes_for <version>: the body of that version's section in CHANGELOG.md (keepachangelog.com).
notes_for() {
  [[ -f CHANGELOG.md ]] || return 0
  awk -v v="$1" '
    /^## / { if (found) exit; if ($2 == "[" v "]" || $2 == v) found = 1; next }
    found && /^\[[^]]*\]: / { exit }
    found && (started || NF) { started = 1; print }
  ' CHANGELOG.md
}

say "Checking the source code"
[[ -z "$(git status --porcelain --untracked-files=all)" ]] || need "the working tree is not clean. Commit or remove what 'git status' lists."
[[ "$(git symbolic-ref --short -q HEAD)" == main ]] || need "this is not the main branch. Run: git switch main"
COMMIT="$(git rev-parse HEAD)"
VERSION="$(sed -n 's/^ *MARKETING_VERSION: *//p' project.yml | tr -d "\"' ")"
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "project.yml has no version like 1.2.3. Set MARKETING_VERSION."
NOTES="$(notes_for "$VERSION")"
[[ -n "$NOTES" ]] || need "CHANGELOG.md says nothing about $VERSION. Write its section, '## [$VERSION] - $(date +%F)'."
! git rev-parse -q --verify "refs/tags/v$VERSION" >/dev/null || need "v$VERSION is already tagged. Raise MARKETING_VERSION in project.yml."
[[ -x Tools/verify-app.sh ]] || need "Tools/verify-app.sh is missing. Add it: a release is not published unchecked."

IDENTITY="-"
TIMESTAMP="--timestamp=none"
if [[ $DRY == no ]]; then
  say "Checking the certificate and the notary profile"
  found="$(security find-identity -v -p codesigning | grep '"Developer ID Application: ' | grep -F -- "${ZCLACK_RELEASE_IDENTITY:-}" || true)"
  # The same certificate in two keychains is listed twice.
  found="$(printf '%s' "$found" | awk '{ print $2 }' | sort -u)"
  [[ -n "$found" ]] || die "no 'Developer ID Application' certificate. Create it as docs/release.md describes."
  [[ "$found" != *$'\n'* ]] || die "there are several 'Developer ID Application' certificates. Set ZCLACK_RELEASE_IDENTITY to the one to use."
  IDENTITY="$found"
  TIMESTAMP="--timestamp" # notarizing needs Apple's timestamp
  xcrun notarytool history --keychain-profile "$PROFILE" >/dev/null 2>&1 ||
    die "the notary profile '$PROFILE' does not work. Run: xcrun notarytool store-credentials $PROFILE"
fi

# A folder of its own for each kind of run, so a dry run's files are never taken for a release.
DIST="build/release"
NAME="Zclack-$VERSION.zip"
if [[ $DRY == yes ]]; then
  DIST="build/release-dry-run"
  NAME="Zclack-$VERSION-dry-run.zip"
fi
rm -rf "${DIST:?}"
mkdir -p "$DIST"
TEMP="$(mktemp -d /tmp/zclack-release.XXXXXX)"
trap 'rm -rf "${TEMP:?}"' EXIT

say "Building zclack $VERSION"
# Ad hoc here whatever the shell says: the copy is signed for release just below.
built="$(ZCLACK_SIGN_IDENTITY="" Tools/ci/build-app.sh)" || die "the build failed. Fix what it says above."
[[ "$built" == */Zclack.app && -d "$built" ]] || die "the build did not produce Zclack.app. Run Tools/ci/build-app.sh and look."
APP="$DIST/Zclack.app"
ditto "$built" "$APP"
# The app holds no other code (check-privacy.sh sees to that), so signing the bundle signs everything.
codesign --force --sign "$IDENTITY" --options runtime "$TIMESTAMP" --entitlements App/Zclack.entitlements "$APP" ||
  die "could not sign the app. Fix what codesign says above."

say "Checking privacy guarantees"
Tools/ci/check-privacy.sh "$APP" || die "the privacy checks failed. Fix what is marked FAIL above."

if [[ $DRY == no ]]; then
  echo "zclack $VERSION, commit ${COMMIT:0:7}, is ready to be sent to Apple for notarizing."
  answer=""
  read -r -p "Send it? [y/N] " answer || true
  [[ "$answer" == [yY] || "$answer" == [yY][eE][sS] ]] || die "stopped. Nothing was sent. Run this again and answer y."
  say "Waiting for Apple (usually minutes)"
  ditto -c -k --keepParent "$APP" "$TEMP/submit.zip"
  # notarytool can exit with 0 when Apple refuses the app, so the answer is read too.
  sent=0
  xcrun notarytool submit "$TEMP/submit.zip" --keychain-profile "$PROFILE" --wait >"$TEMP/notary" 2>&1 || sent=$?
  cat "$TEMP/notary"
  [[ $sent == 0 ]] && grep -Eq '^ *status: Accepted *$' "$TEMP/notary" ||
    die "Apple did not accept the app. Read why: xcrun notarytool log <id above> --keychain-profile $PROFILE"
  xcrun stapler staple "$APP" || die "could not staple the ticket. Run this again in a few minutes."
  spctl --assess --type execute --verbose=2 "$APP" || die "Gatekeeper rejects the app. Read what spctl says above."
fi

say "Packing"
# A zip rather than a disk image: one command, nothing more to sign, and Homebrew opens it as it is.
# The ticket is stapled to the app inside, so it opens without a network.
ditto -c -k --keepParent "$APP" "$DIST/$NAME"
rm -rf "${APP:?}" # keep one copy, so macOS never opens or lists this one

# discard <message>: stops, and leaves no archive that could be published.
discard() {
  rm -f "${DIST:?}/${NAME:?}"
  die "$1"
}
if [[ -x Tools/verify-app.sh ]]; then
  say "Checking the packed app"
  ditto -x -k "$DIST/$NAME" "$TEMP/unpacked"
  Tools/verify-app.sh "$TEMP/unpacked/Zclack.app" || discard "Tools/verify-app.sh rejects the packed app. Fix what it says above."
fi
[[ $DRY == yes || "$(git rev-parse HEAD) $(git status --porcelain --untracked-files=all)" == "$COMMIT " ]] ||
  discard "the source code changed during the build. Run this again and leave the folder alone."

(cd "$DIST" && shasum -a 256 "$NAME" >"$NAME.sha256")
SHA="$(awk '{ print $1 }' "$DIST/$NAME.sha256")"
printf '%s\n' "$NOTES" >"$DIST/notes.md"
cat >"$DIST/zclack.rb" <<CASK
cask "zclack" do
  version "$VERSION"
  sha256 "$SHA"

  url "https://github.com/$REPO/releases/download/v#{version}/Zclack-#{version}.zip"
  name "zclack"
  desc "Private dictation for the menu bar"
  homepage "https://github.com/$REPO"

  depends_on arch: :arm64
  depends_on macos: :tahoe

  app "Zclack.app"

  zap trash: "~/Library/Containers/dev.zclack.app"

  caveats "Quit zclack before you upgrade: replacing a running app can lose a dictation."
end
CASK

publish() {
  cat <<CMDS
  git tag -a v$VERSION $COMMIT -m "zclack $VERSION"
  git push origin v$VERSION
  gh release create v$VERSION --repo $REPO --verify-tag --title "zclack $VERSION" --notes-file build/release/notes.md build/release/Zclack-$VERSION.zip build/release/Zclack-$VERSION.zip.sha256
  cp build/release/zclack.rb "\$(brew --repository chaz8081/tap)/Casks/zclack.rb"   # then commit and push in the tap
CMDS
}
echo
if [[ $DRY == yes ]]; then
  say "Dry run finished. The files are in $DIST. They are not for publishing."
  echo "A release would end with these commands:"
else
  say "The release is ready in $DIST. Nothing has been tagged or published."
  echo "To publish it, run these yourself:"
fi
publish
