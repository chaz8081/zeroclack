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
# A build slow enough to type during.
printf '#!/usr/bin/env bash\nsleep 1\nexec "%s"\n' "$WORK/build" >"$WORK/slowbuild"
chmod +x "$WORK/build" "$WORK/slowbuild" "$WORK/badmv" "$WORK/check" "$WORK/hangup"
mkdir -p "$WORK/Applications" "$WORK/models/Models/parakeet-tdt-0.6b-v3" "$WORK/models/Models/silero-vad"

# Every run of the installer goes through this: the sandbox folders, and the fake's process name,
# so it can never reach /Applications or the real zclack.
sandboxed() {
  env ZCLACK_INSTALL_DIR="$WORK/Applications" ZCLACK_CONTAINER="$WORK/container" \
    ZCLACK_BUILD_COMMAND="${BUILD_WITH:-$WORK/build}" ZCLACK_CHECK_COMMAND="${CHECK_WITH:-$WORK/check}" \
    ZCLACK_OPEN_COMMAND="${OPEN_WITH:-true}" \
    ZCLACK_MV="${MV_WITH:-mv}" ZCLACK_PROCESS_NAME="$NAME" ZCLACK_QUIT_TIMEOUT=1 ZCLACK_SIGN_IDENTITY=- \
    ZCLACK_MODELS="$WORK/models" "$@"
}
# run <input> <args...>: runs the installer with <input> and a newline on stdin.
run() {
  local input="$1"; shift
  echo "$input" | sandboxed "$INSTALL" "$@" >"$WORK/out" 2>&1
}
# The same with no input at all.
run_unattended() { sandboxed "$INSTALL" "$@" </dev/null >"$WORK/out" 2>&1; }
stops_unattended() { local got=0; run_unattended "$@" || got=$?; [[ $got == 1 ]]; }
# expect reads a one-line { … } list as a single pattern, so the lists below have no braces.
# In a real terminal (expect): Return typed during the build, then Ctrl-C at the question.
cat >"$WORK/terminal.exp" <<'EXP'
set timeout 20
spawn -noecho {*}$argv
send "\r"
expect "press Return" {} timeout { exit 2 } eof { exit 3 }
set timeout 3
expect "Quitting zclack" { exit 4 } eof { exit 5 } timeout {}
send "\003"
expect eof
exit [lindex [wait] 3]
EXP
ctrl_c_at_the_question() {
  local got=0
  BUILD_WITH="$WORK/slowbuild" sandboxed /usr/bin/expect "$WORK/terminal.exp" "$INSTALL" "$@" >"$WORK/out" 2>&1 || got=$?
  [[ $got == 130 ]]
}
# The user quits zclack at the question instead of pressing Return: the installer carries on.
cat >"$WORK/quits.exp" <<'EXP'
set timeout 20
set pid [lindex $argv 0]
spawn -noecho {*}[lrange $argv 1 end]
expect "press Return" {} timeout { exit 2 } eof { exit 3 }
exec kill -KILL $pid
expect timeout { exit 4 } eof {}
exit [lindex [wait] 3]
EXP
user_quits_at_the_question() {
  sandboxed /usr/bin/expect "$WORK/quits.exp" "$FAKE_PID" "$INSTALL" >"$WORK/out" 2>&1
}
# Starts the fake zclack; with an argument, one that ignores the request to quit.
start_fake() { "$WORK/$NAME" ${1+"$@"} & FAKE_PID=$!; sleep 0.3; }
alive() { kill -0 "$FAKE_PID" 2>/dev/null; }
stop_fake() { kill -KILL "$FAKE_PID" 2>/dev/null || true; wait "$FAKE_PID" 2>/dev/null || true; FAKE_PID=""; }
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
check "without a running zclack there is no question" silent_on "press Return"
check "the build copy is removed" test ! -e "$WORK/built/Zclack.app"
check "the privacy check sees the copy that gets installed" grep -qx "$NEW" "$WORK/checked"

mkdir -p "$WORK/container"; echo keep >"$WORK/container/settings"
echo 2.0 >"$WORK/version"
start_fake
check "an update with no one to answer stops" stops_unattended
check "an unanswered update says what happened" says "zclack is still running and nothing was changed"
check "an unanswered update leaves zclack running" alive
check "an unanswered update keeps the old version" is_version 1.0
check "any other answer than Return stops the update" fails n
check "a refused update leaves zclack running" alive
check "a refused update keeps the old version" is_version 1.0
check "a refused update leaves no temporary files" no_leftovers
check "Ctrl-C at the question stops the update" ctrl_c_at_the_question
check "Ctrl-C leaves zclack running" alive
check "Ctrl-C keeps the old version" is_version 1.0
check "Ctrl-C leaves no temporary files" no_leftovers
check "a stop before quitting does not claim zclack was quit" silent_on "zclack was quit"
check "update succeeds after Return" run ""
check "the update warns before quitting" says "Finish any dictation, then press Return to quit zclack and install."
# 143 means the installer's TERM ended it. If it is still running, the KILL here makes it 137.
kill -KILL "$FAKE_PID" 2>/dev/null || true
STATUS=0; wait "$FAKE_PID" 2>/dev/null || STATUS=$?; FAKE_PID=""
check "update quits the running zclack" test "$STATUS" = 143
check "update installs the new version" is_version 2.0
check "update leaves no temporary files" no_leftovers
check "update keeps settings" test -f "$WORK/container/settings"

start_fake
check "the update carries on when the user quits zclack" user_quits_at_the_question
check "it says so" says "zclack has quit"
check "and installs" is_version 2.0
stop_fake

check "--version shows both versions" run n --version
check "--version names the installed one" says "Installed:        2.0 ("
check "--version names this source code" says "This source code: $(sed -n 's/^ *MARKETING_VERSION: *//p' "$(dirname "$INSTALL")/../project.yml") ($(git -C "$(dirname "$INSTALL")" rev-list --count HEAD))"
check "--version says how to update" says "To install this version: Tools/install.sh"

echo 3.0 >"$WORK/version"
CHECK_WITH=false check "failed privacy check stops the install" fails n
check "failed privacy check keeps the old version" is_version 2.0
MV_WITH="$WORK/badmv" check "failed swap reports failure" fails n
check "failed swap says the old version is back" says "The old one is back in place."
check "failed swap restores the old version" is_version 2.0
check "failed swap leaves no temporary files" no_leftovers

start_fake stubborn
check "zclack that won't quit stops the install" fails ""
check "zclack that won't quit keeps the old version" is_version 2.0
check "zclack that won't quit is not said to have quit" silent_on "zclack was quit"
stop_fake

start_fake
MV_WITH="$WORK/badmv" check "a failure after quitting reports failure" fails ""
check "it says zclack was quit and how to open it" says "zclack was quit. To open it again: open \"$APP\""
stop_fake

# A leftover old copy that can't be deleted stops the install before zclack is quit.
mkdir -p "$OLD/locked"; touch "$OLD/locked/file"; chmod 555 "$OLD/locked"
start_fake
check "a stuck old copy stops the install" fails ""
check "a stuck old copy is named" says "could not delete $OLD"
check "a stuck old copy leaves zclack running" alive
check "a stuck old copy is found before asking to quit" silent_on "press Return"
stop_fake
chmod -R u+w "$OLD"; rm -rf "$OLD"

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

start_fake
check "an unanswered uninstall stops" stops_unattended --uninstall
check "an unanswered uninstall leaves zclack running" alive
check "an unanswered uninstall keeps the app" test -d "$APP"
check "Ctrl-C at the question stops the uninstall" ctrl_c_at_the_question --uninstall
check "Ctrl-C keeps zclack and the app" test -d "$APP" -a -n "$(pgrep -x "$NAME")"
check "uninstall succeeds after Return" run $'\nn' --uninstall
check "the uninstall warns before quitting" says "Finish any dictation, then press Return to quit zclack and uninstall."
check "uninstall quits zclack" test -z "$(pgrep -x "$NAME")"
stop_fake
check "uninstall reminds about Login Items" says "System Settings → General → Login Items"
check "reinstall after that succeeds" run n
check "uninstall succeeds" run n --uninstall
check "without a running zclack uninstall asks nothing about it" silent_on "press Return"
check "uninstall removes leftover copies" no_leftovers
check "uninstall removes the app" test ! -e "$WORK/Applications/Zclack.app"
check "uninstall keeps data by default" test -f "$WORK/container/settings"
check "uninstall deletes data after a yes" run y --uninstall
check "data is gone after a yes" test ! -e "$WORK/container"
check "unknown options are refused" fails n --nope

# doctor.sh, and the installer stopping at what it finds.
DOCTOR="$ROOT/Tools/doctor.sh"
BIN="$WORK/bin"; mkdir -p "$BIN" "$WORK/readonly"; chmod 555 "$WORK/readonly"
SYSTEM_PATH=/usr/bin:/bin:/usr/sbin:/sbin # no Homebrew, so no XcodeGen
doctor() { "$@" >"$WORK/out" 2>&1; }
finds() { ! doctor "$@"; }
check "the doctor finds nothing to fix for an install" doctor sandboxed "$DOCTOR" --prerequisites
check "the doctor says so" says "OK    XcodeGen"
check "a missing XcodeGen is found" finds sandboxed env PATH="$SYSTEM_PATH" "$DOCTOR" --prerequisites
check "it says how to get XcodeGen" says "Run: brew install xcodegen"
check "a missing certificate is found" finds sandboxed env ZCLACK_SIGN_IDENTITY="zclack no such certificate" "$DOCTOR" --prerequisites
check "it says where to read about it" says 'see "Signing certificate" in docs/user-guide/install.md'
check "a missing Xcode is found" finds sandboxed env DEVELOPER_DIR="$WORK/none" "$DOCTOR" --prerequisites
check "it says Xcode is missing" says "FIX   Xcode is missing."
check "no write access is found" finds sandboxed env ZCLACK_INSTALL_DIR="$WORK/readonly" "$DOCTOR" --prerequisites
check "it names the folder" says "FIX   You can't write to $WORK/readonly."
check "damaged speech models are found" finds sandboxed "$DOCTOR"
check "it says so" says "FIX   The speech models are damaged or incomplete."
check "a missing app is a note, not a fault" says "NOTE  zclack is not installed in"
check "unknown doctor options are refused" finds "$DOCTOR" --nope
two_problems() { finds sandboxed env PATH="$SYSTEM_PATH" ZCLACK_INSTALL_DIR="$WORK/readonly" "$INSTALL"; }
check "the installer stops when something is missing" two_problems
check "the installer lists every problem at once" test "$(grep -c '^FIX ' "$WORK/out")" == 2
check "the installer builds nothing then" silent_on "Building zclack"

# The same through Task, when it is installed.
if TASK="$(command -v task)"; then
  as_task() { sandboxed "$TASK" -t "$ROOT/Taskfile.yml" "$@"; }
  check "task setup without Homebrew fails" finds sandboxed env PATH="$SYSTEM_PATH" "$TASK" -t "$ROOT/Taskfile.yml" setup
  check "it says where to get Homebrew" says "https://brew.sh"
  printf '#!/bin/bash\n[[ "$*" == "install xcodegen" ]] || exit 1\ncp /usr/bin/true "%s/xcodegen"\n' "$BIN" >"$BIN/brew"; chmod +x "$BIN/brew"
  check "task setup installs XcodeGen with Homebrew" doctor sandboxed env PATH="$BIN:$SYSTEM_PATH" "$TASK" -t "$ROOT/Taskfile.yml" setup
  check "then nothing is left to fix" says "OK    XcodeGen"
  echo 5.0 >"$WORK/version"
  check "task install installs" doctor as_task install
  check "it is the new version" is_version 5.0
  start_fake; echo 6.0 >"$WORK/version"
  task_waits() { sandboxed /usr/bin/expect "$WORK/quits.exp" "$FAKE_PID" "$TASK" -t "$ROOT/Taskfile.yml" install >"$WORK/out" 2>&1; }
  check "task install waits at the installer's question in a terminal" task_waits
  check "and then installs" is_version 6.0
  stop_fake
  check "task version shows the installed version" doctor as_task version
  check "it is the installed one" says "6.0 (1)"
  check "task uninstall removes the app" doctor as_task uninstall
  check "the app is gone" test ! -e "$APP"
else
  echo "SKIP  Task is not installed: Taskfile.yml not tested"
fi

[[ $FAIL == 0 ]] || exit 1
echo "Installer tests passed."
