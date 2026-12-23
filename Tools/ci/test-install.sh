#!/usr/bin/env bash
# Tests Tools/install.sh against temporary folders and a tiny fake app. Never touches
# /Applications, the real container or a running zclack.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
INSTALL="${ZCLACK_INSTALL_SCRIPT:-$ROOT/Tools/install.sh}"
WORK="$(mktemp -d /tmp/zclack-install.XXXXXX)"
FAKE_PID=""
finish() {
  [[ -z "$FAKE_PID" ]] || kill -KILL "$FAKE_PID" 2>/dev/null || true
  chmod -R u+w "$WORK"; rm -rf "$WORK"
}
trap finish EXIT
FAIL=0
pass() { echo "PASS  $1"; }
fail() { echo "FAIL  $1"; sed 's/^/      /' "$WORK/out"; FAIL=1; }
check() { local name="$1"; shift; if "$@"; then pass "$name"; else fail "$name"; fi; }

# At most 15 characters: pgrep -x compares the kernel's short process name.
NAME="zclackfake$((RANDOM % 9999))"
printf '#include <signal.h>\n#include <unistd.h>\nint main(int c, char **v) { if (c > 1) signal(SIGTERM, SIG_IGN); sleep(600); return 0; }\n' >"$WORK/fake.c"
xcrun clang -o "$WORK/$NAME" "$WORK/fake.c"

# The fake build: signs an app whose version is $WORK/version and prints its path.
cat >"$WORK/build" <<SH
#!/usr/bin/env bash
set -euo pipefail
APP="$WORK/built/Zclack.app"
rm -rf "\$APP"; mkdir -p "\$APP/Contents/MacOS"
cp "$WORK/$NAME" "\$APP/Contents/MacOS/Zclack"
/usr/libexec/PlistBuddy -c "Add :CFBundleExecutable string Zclack" -c "Add :CFBundleIdentifier string dev.zclack.installtest" \
  -c "Add :CFBundleShortVersionString string \$(cat "$WORK/version")" -c "Add :CFBundleVersion string 1" "\$APP/Contents/Info.plist" >/dev/null
codesign --force --sign - "\$APP" 2>/dev/null
echo "\$APP"
SH
# An mv that fails when moving the new app into place.
cat >"$WORK/badmv" <<'SH'
#!/usr/bin/env bash
[[ "$1" == *.new ]] && exit 1
exec mv "$@"
SH
# The fake privacy check: needs an app bundle, and records which one it was given.
cat >"$WORK/check" <<SH
#!/usr/bin/env bash
[[ -f "\${1:-}/Contents/Info.plist" && -x "\$1/Contents/MacOS/Zclack" ]] || exit 1
echo "\$1" >"$WORK/checked"
SH
# A privacy check during which the terminal window is closed.
cat >"$WORK/hangup" <<'SH'
#!/usr/bin/env bash
kill -HUP "$PPID"
SH
chmod +x "$WORK/build" "$WORK/badmv" "$WORK/check" "$WORK/hangup"
mkdir -p "$WORK/Applications" "$WORK/models/Models/parakeet-tdt-0.6b-v3" "$WORK/models/Models/silero-vad"

# run <answer> <args...>: runs the installer in the sandbox folders.
run() {
  local answer="$1"; shift
  echo "$answer" | env ZCLACK_INSTALL_DIR="$WORK/Applications" ZCLACK_CONTAINER="$WORK/container" \
    ZCLACK_BUILD_COMMAND="${BUILD_WITH:-$WORK/build}" ZCLACK_CHECK_COMMAND="${CHECK_WITH:-$WORK/check}" \
    ZCLACK_OPEN_COMMAND="${OPEN_WITH:-true}" \
    ZCLACK_MV="${MV_WITH:-mv}" ZCLACK_PROCESS_NAME="$NAME" ZCLACK_QUIT_TIMEOUT=1 ZCLACK_SIGN_IDENTITY=- \
    ZCLACK_MODELS="$WORK/models" "$INSTALL" "$@" >"$WORK/out" 2>&1
}
installed() { /usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$WORK/Applications/Zclack.app/Contents/Info.plist"; }
is_version() { [[ "$(installed)" == "$1" ]]; }
no_leftovers() { [[ ! -e "$WORK/Applications/.Zclack.app.new" && ! -e "$WORK/Applications/.Zclack.app.old" ]]; }
fails() { ! run "$@"; }
says() { grep -qF -- "$1" "$WORK/out"; }
silent_on() { ! says "$1"; }
env_hangup() { CHECK_WITH="$WORK/hangup" exits 130 n; }
exits() { local want="$1" got=0; shift; run "$@" || got=$?; [[ $got == "$want" ]]; }
APP="$WORK/Applications/Zclack.app"
OLD="$WORK/Applications/.Zclack.app.old"
NEW="$WORK/Applications/.Zclack.app.new"

echo 1.0 >"$WORK/version"
check "fresh install succeeds" run n
check "fresh install puts the app in place" is_version 1.0
check "the build copy is removed" test ! -e "$WORK/built/Zclack.app"
check "the privacy check sees the copy that gets installed" grep -qx "$NEW" "$WORK/checked"

mkdir -p "$WORK/container"; echo keep >"$WORK/container/settings"
echo 2.0 >"$WORK/version"
"$WORK/$NAME" & FAKE_PID=$!
sleep 0.3
check "update succeeds while zclack runs" run n
# 143 means the installer's TERM ended it. If it is still running, the KILL here makes it 137.
kill -KILL "$FAKE_PID" 2>/dev/null || true
STATUS=0; wait "$FAKE_PID" 2>/dev/null || STATUS=$?; FAKE_PID=""
check "update quits the running zclack" test "$STATUS" = 143
check "update installs the new version" is_version 2.0
check "update leaves no temporary files" no_leftovers
check "update keeps settings" test -f "$WORK/container/settings"

echo 3.0 >"$WORK/version"
CHECK_WITH=false check "failed privacy check stops the install" fails n
check "failed privacy check keeps the old version" is_version 2.0
MV_WITH="$WORK/badmv" check "failed swap reports failure" fails n
check "failed swap says the old version is back" says "The old one is back in place."
check "failed swap restores the old version" is_version 2.0
check "failed swap leaves no temporary files" no_leftovers

"$WORK/$NAME" stubborn & FAKE_PID=$!
sleep 0.3
check "zclack that won't quit stops the install" fails n
check "zclack that won't quit keeps the old version" is_version 2.0
kill -KILL "$FAKE_PID"; wait "$FAKE_PID" 2>/dev/null || true; FAKE_PID=""

check "closing the terminal stops the install" env_hangup
check "closing the terminal keeps the old version" is_version 2.0
check "closing the terminal leaves no temporary files" no_leftovers

mv "$APP" "$OLD"
MV_WITH="$WORK/badmv" check "failed swap after a hard kill reports failure" fails n
check "failed swap after a hard kill keeps the old version" is_version 2.0

rm -rf "$APP"
MV_WITH="$WORK/badmv" check "failed first install reports failure" fails n
check "failed first install claims no old version" silent_on "back in place"

BUILD_WITH=false check "failed build stops the install" fails n
check "failed build suggests fetching the models again" says "delete \"$WORK/models/Models\" and run this again"

OPEN_WITH=false check "an app that won't open is still a successful install" run n
check "it says the app is installed" says "==> Installed zclack 3.0"
check "it says how to open it" says "Open $APP"

# An old copy that can't be deleted: a folder in it is read-only.
mkdir "$APP/Contents/locked"; touch "$APP/Contents/locked/file"; chmod 555 "$APP/Contents/locked"
echo 4.0 >"$WORK/version"
check "an old copy that can't be deleted does not fail the update" run n
check "it names the old copy" says "$OLD"
check "it installs the new version anyway" is_version 4.0
chmod -R u+w "$OLD"; rm -rf "$OLD"

rm -rf "$APP"; ln -s "$WORK/nowhere" "$APP"
check "a dangling link at the app's place is replaced" run n
check "the app replaces the link" test ! -L "$APP" -a -d "$APP"
rm -rf "$APP"; ln -s "$WORK/nowhere" "$APP"
check "uninstall removes a dangling link" run n --uninstall
check "the dangling link is gone" test ! -L "$APP"
check "reinstall succeeds" run n

mkdir -p "$OLD" "$NEW"
chmod 555 "$WORK/Applications"
"$WORK/$NAME" & FAKE_PID=$!
sleep 0.3
check "uninstall without write access fails" fails n --uninstall
check "uninstall without write access says why" says "you can't write to"
check "uninstall without write access leaves zclack running" kill -0 "$FAKE_PID"
kill -KILL "$FAKE_PID"; wait "$FAKE_PID" 2>/dev/null || true; FAKE_PID=""
chmod 755 "$WORK/Applications"

check "uninstall succeeds" run n --uninstall
check "uninstall removes leftover copies" no_leftovers
check "uninstall removes the app" test ! -e "$WORK/Applications/Zclack.app"
check "uninstall keeps data by default" test -f "$WORK/container/settings"
check "uninstall deletes data after a yes" run y --uninstall
check "data is gone after a yes" test ! -e "$WORK/container"
check "unknown options are refused" fails n --nope

[[ $FAIL == 0 ]] || exit 1
echo "Installer tests passed."
