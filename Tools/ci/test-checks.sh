#!/usr/bin/env bash
# Shows each check fails on a deliberate violation, so a passing run means something.
# Each violation must make the check exit non-zero AND print the expected FAIL line, so a
# check failing for an unrelated reason does not count as catching the violation.
# Usage: test-checks.sh [path/to/Zclack.app]   (builds Release if no path is given)
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
if [[ $# -ge 1 ]]; then APP="$1"; else APP="$("$ROOT/Tools/ci/build-app.sh")"; fi
PRIVACY="$ROOT/Tools/ci/check-privacy.sh"
LICENSES="$ROOT/Tools/ci/check-licenses.sh"
WORK="$(mktemp -d /tmp/zclack-checks.XXXXXX)"; trap 'wait; chmod -R u+rwx "$WORK"; rm -rf "$WORK"' EXIT
FAIL=0

# The checks only read their inputs, so they run in the background, a few at a time, while the
# next inputs are prepared. Each one's result goes to its own numbered file; settle waits for
# all of them and prints the results in order. Call settle before changing or deleting an input
# that a check may still be reading.
JOBS="${ZCLACK_CHECK_JOBS:-6}"
COUNT=0
PRINTED=0
section() { settle; echo "--- $1"; }
start() {  # start <function> <args...>
  while [[ "$(jobs -rp | wc -l)" -ge "$JOBS" ]]; do sleep 0.05; done
  COUNT=$((COUNT + 1))
  "$1" "$WORK/output.$COUNT" "${@:2}" >"$WORK/result.$COUNT" 2>&1 &
}
settle() {
  wait
  while [[ $PRINTED -lt $COUNT ]]; do
    PRINTED=$((PRINTED + 1))
    cat "$WORK/result.$PRINTED"
    # Anything but a PASS counts as a failure, also a check that ended without saying anything.
    if ! head -1 "$WORK/result.$PRINTED" | grep -q '^PASS  ' || grep -q '^FAIL  ' "$WORK/result.$PRINTED"; then
      echo "FAIL  check $PRINTED did not pass"; FAIL=1
    fi
  done
}

# expect_fail <description> <regex the FAIL line must match> <command...>
expect_fail() { start caught "$@"; }
caught() {
  local out="$1" desc="$2" pattern="$3"; shift 3
  if "$@" >"$out" 2>&1; then
    echo "FAIL  check did not catch: $desc"; sed 's/^/      /' "$out"
  elif ! grep -Eq "^FAIL  .*($pattern)" "$out"; then
    echo "FAIL  check failed, but not with the expected message for: $desc (wanted /$pattern/)"
    sed 's/^/      /' "$out"
  else
    echo "PASS  caught: $desc"
  fi
}

# expect_each <description> <regex> [<description> <regex>...] -- <command...>
# One run for several violations planted together: each needs a FAIL line of its own.
expect_each() { start caught_each "$@"; }
caught_each() {
  local out="$1" rc=0 i; shift
  local wanted=()
  while [[ "$1" != -- ]]; do wanted+=("$1" "$2"); shift 2; done
  shift
  "$@" >"$out" 2>&1 || rc=$?
  for ((i = 0; i < ${#wanted[@]}; i += 2)); do
    if [[ $rc != 0 ]] && grep -Eq "^FAIL  .*(${wanted[i + 1]})" "$out"; then
      echo "PASS  caught: ${wanted[i]}"
    else
      echo "FAIL  check did not catch: ${wanted[i]} (wanted /${wanted[i + 1]}/, exit $rc)"; sed 's/^/      /' "$out"
    fi
  done
}

# expect_pass <description> <regex a PASS line must match> <command...>
expect_pass() { start passed "$@"; }
passed() {
  local out="$1" desc="$2" pattern="$3"; shift 3
  if ! "$@" >"$out" 2>&1; then
    echo "FAIL  should pass: $desc"; sed 's/^/      /' "$out"
  elif ! grep -Eq "^PASS  .*($pattern)" "$out"; then
    echo "FAIL  passed without the expected PASS line for: $desc (wanted /$pattern/)"
    sed 's/^/      /' "$out"
  else
    echo "PASS  passes: $desc"
  fi
}

sign() {  # sign <codesign args...>: fails the self-test loudly if signing fails
  codesign --force --sign - "$@" 2>"$WORK/sign.err" || { cat "$WORK/sign.err"; echo "FAIL  codesign $*"; exit 1; }
}

codesign -d --entitlements - --xml "$APP" >"$WORK/base.entitlements" 2>"$WORK/sign.err" \
  || { cat "$WORK/sign.err"; echo "FAIL  cannot read entitlements of $APP"; exit 1; }

# copy_app <name>: a fresh copy of the clean app at $WORK/<name>.app
copy_app() { rm -rf "$WORK/$1.app"; cp -Rc "$APP" "$WORK/$1.app"; }

# resign_with <name> <PlistBuddy command>...: copy, edit the entitlements, re-sign with runtime.
resign_with() {
  local name="$1"; shift
  copy_app "$name"
  cp "$WORK/base.entitlements" "$WORK/$name.entitlements"
  for cmd in "$@"; do /usr/libexec/PlistBuddy -c "$cmd" "$WORK/$name.entitlements" >/dev/null; done
  sign --options runtime --entitlements "$WORK/$name.entitlements" "$WORK/$name.app"
}

section "privacy: entitlements"
resign_with NetClient "Add :com.apple.security.network.client bool true"
expect_fail "network.client entitlement" "not allowed: com.apple.security.network.client" "$PRIVACY" "$WORK/NetClient.app"

resign_with NetServer "Add :com.apple.security.network.server bool true"
expect_fail "network.server entitlement" "not allowed: com.apple.security.network.server" "$PRIVACY" "$WORK/NetServer.app"

resign_with TempException \
  "Add :com.apple.security.temporary-exception.mach-lookup.global-name array" \
  "Add :com.apple.security.temporary-exception.mach-lookup.global-name:0 string com.example.service"
expect_fail "temporary-exception entitlement" "not allowed: com.apple.security.temporary-exception" "$PRIVACY" "$WORK/TempException.app"

resign_with LibValidation "Add :com.apple.security.cs.disable-library-validation bool true"
expect_fail "non-allowlisted key (disable-library-validation)" "not allowed: com.apple.security.cs.disable-library-validation" "$PRIVACY" "$WORK/LibValidation.app"

resign_with GetTaskAllow "Add :com.apple.security.get-task-allow bool true"
expect_fail "get-task-allow entitlement" "not allowed: com.apple.security.get-task-allow" "$PRIVACY" "$WORK/GetTaskAllow.app"

# Model import may read the folder the user picks, nothing more (ADR-016).
resign_with UserSelectedRW "Add :com.apple.security.files.user-selected.read-write bool true"
expect_fail "user-selected read-write file access" "not allowed: com.apple.security.files.user-selected.read-write" "$PRIVACY" "$WORK/UserSelectedRW.app"

resign_with Bookmarks "Add :com.apple.security.files.bookmarks.app-scope bool true"
expect_fail "security-scoped bookmarks" "not allowed: com.apple.security.files.bookmarks.app-scope" "$PRIVACY" "$WORK/Bookmarks.app"

resign_with Downloads "Add :com.apple.security.files.downloads.read-only bool true"
expect_fail "Downloads folder access" "not allowed: com.apple.security.files.downloads.read-only" "$PRIVACY" "$WORK/Downloads.app"

resign_with UserSelectedFalse "Set :com.apple.security.files.user-selected.read-only false"
expect_fail "user-selected read-only set to false" "com.apple.security.files.user-selected.read-only must be true" "$PRIVACY" "$WORK/UserSelectedFalse.app"

resign_with NoSandbox "Delete :com.apple.security.app-sandbox"
expect_fail "sandbox removed" "com.apple.security.app-sandbox must be true" "$PRIVACY" "$WORK/NoSandbox.app"

resign_with SandboxFalse "Set :com.apple.security.app-sandbox false"
expect_fail "sandbox set to false" "com.apple.security.app-sandbox must be true" "$PRIVACY" "$WORK/SandboxFalse.app"

section "privacy: signature, executable and nested code"
copy_app NoRuntime
sign --entitlements "$WORK/base.entitlements" "$WORK/NoRuntime.app"
expect_fail "hardened runtime off" "hardened runtime not enabled" "$PRIVACY" "$WORK/NoRuntime.app"

# A small executable, built here, to plant inside app copies.
printf 'int main(void){return 0;}\n' >"$WORK/tool.c"
xcrun clang "$WORK/tool.c" -o "$WORK/tool"
printf 'void WhisperKitPlanted(void){}\nint main(void){WhisperKitPlanted();return 0;}\n' >"$WORK/planted.c"
xcrun clang "$WORK/planted.c" -o "$WORK/planted"
# A stub as large as the real app: its `nm -u` output exceeds a pipe buffer (64 KB), so a check
# that pipes nm into `grep -q` under pipefail would see nm die of SIGPIPE and pass it. nm sorts by
# name, so _PrivateCloudComputeStub comes before the 8000 _pad_N symbols.
PADS=8000
{ i=0; while [[ $i -lt $PADS ]]; do echo "extern void pad_$i(void);"; i=$((i + 1)); done
  echo "void PrivateCloudComputeStub(void);"
  echo "int main(void){"
  i=0; while [[ $i -lt $PADS ]]; do echo "pad_$i();"; i=$((i + 1)); done
  echo "PrivateCloudComputeStub();return 0;}"; } >"$WORK/cloud.c"
xcrun clang -arch arm64 -Wl,-undefined,dynamic_lookup "$WORK/cloud.c" -o "$WORK/cloud"
xcrun nm -u "$WORK/cloud" >"$WORK/cloud-nm.txt" || { echo "FAIL  nm failed on the Private Cloud Compute stub"; exit 1; }
CLOUD_NM_BYTES="$(wc -c <"$WORK/cloud-nm.txt" | tr -d ' ')"
if [[ "$CLOUD_NM_BYTES" -le 65536 ]] || ! grep -q "_PrivateCloudComputeStub" "$WORK/cloud-nm.txt"; then
  echo "FAIL  Private Cloud Compute stub too small to reproduce the real app ($CLOUD_NM_BYTES bytes of nm -u)"; exit 1
fi
echo "PASS  Private Cloud Compute stub has $CLOUD_NM_BYTES bytes of nm -u output, like the real app"
# A string reference only: no PrivateCloudCompute symbol for nm to list.
printf '#include <stdio.h>\nint main(void){puts("PrivateCloudComputeLanguageModel");return 0;}\n' >"$WORK/cloud-string.c"
xcrun clang -arch arm64 "$WORK/cloud-string.c" -o "$WORK/cloud-string"

copy_app Nested
mkdir "$WORK/Nested.app/Contents/Helpers"
cp "$WORK/tool" "$WORK/Nested.app/Contents/Helpers/tool"
sign "$WORK/Nested.app/Contents/Helpers/tool"
sign --options runtime --entitlements "$WORK/base.entitlements" "$WORK/Nested.app"
expect_fail "nested Mach-O in Contents/Helpers" "nested code: Mach-O Contents/Helpers/tool" "$PRIVACY" "$WORK/Nested.app"

# Renamed executable: the check must follow CFBundleExecutable, not assume "Zclack".
rename_exe() {  # rename_exe <name> <new executable file>
  copy_app "$1"
  rm "$WORK/$1.app/Contents/MacOS/Zclack"
  cp "$2" "$WORK/$1.app/Contents/MacOS/Renamed"
  /usr/libexec/PlistBuddy -c "Set :CFBundleExecutable Renamed" "$WORK/$1.app/Contents/Info.plist"
  sign --options runtime --entitlements "$WORK/base.entitlements" "$WORK/$1.app"
}
rename_exe RenamedClean "$APP/Contents/MacOS/Zclack"
expect_pass "renamed executable is found and checked" "no nested code \(only Contents/MacOS/Renamed\)" "$PRIVACY" "$WORK/RenamedClean.app"
rename_exe RenamedPlanted "$WORK/planted"
expect_fail "renamed executable containing WhisperKit code" "WhisperKit code linked" "$PRIVACY" "$WORK/RenamedPlanted.app"

rename_exe RenamedCloud "$WORK/cloud"
expect_fail "executable referencing Private Cloud Compute, with 64 KB+ of nm -u output" "executable references Private Cloud Compute \(arm64\)" "$PRIVACY" "$WORK/RenamedCloud.app"
rename_exe CloudString "$WORK/cloud-string"
expect_fail "executable naming Private Cloud Compute in a string only" "executable contains the string PrivateCloudCompute" "$PRIVACY" "$WORK/CloudString.app"

copy_app MissingExe
rm "$WORK/MissingExe.app/Contents/MacOS/Zclack"
expect_fail "missing executable" "executable missing" "$PRIVACY" "$WORK/MissingExe.app"

section "privacy: link inputs and launch-time offline mode"
PBXPROJ="$ROOT/Zclack.xcodeproj/project.pbxproj"
awk '/End XCSwiftPackageProductDependency section/ {
       print "\t\tDEADBEEFDEADBEEFDEADBEEF /* FluidModelDownload */ = {"
       print "\t\t\tisa = XCSwiftPackageProductDependency;"
       print "\t\t\tproductName = FluidModelDownload;"
       print "\t\t};"
     } { print }' "$PBXPROJ" >"$WORK/extra.pbxproj"
expect_fail "extra package product in the project" "not in the allowlist: FluidModelDownload" \
  env ZCLACK_PBXPROJ="$WORK/extra.pbxproj" "$PRIVACY" "$APP"

# The dependency stays, pointing at another allowed product, so only the missing one can fail.
sed 's/productName = AppleSpeechEngine;/productName = ZclackCore;/' "$PBXPROJ" >"$WORK/missing.pbxproj"
expect_fail "package product missing from the project" "expected package product: AppleSpeechEngine" \
  env ZCLACK_PBXPROJ="$WORK/missing.pbxproj" "$PRIVACY" "$APP"

# To a file, not `find | head`: under pipefail, head exiting early can kill find with SIGPIPE.
find "$ROOT/build/DerivedData.noindex/Build/Intermediates.noindex" -path '*/Release/*' -name Zclack.LinkFileList >"$WORK/link-lists.txt" \
  || { echo "FAIL  cannot search build/DerivedData.noindex for Zclack.LinkFileList"; exit 1; }
LINK_LIST="$(head -1 "$WORK/link-lists.txt")"
[[ -n "$LINK_LIST" ]] || { echo "FAIL  no Release Zclack.LinkFileList to copy"; exit 1; }
{ cat "$LINK_LIST"; echo "$ROOT/build/DerivedData.noindex/Build/Products/Release/WhisperKit.o"; } >"$WORK/whisper.LinkFileList"
expect_fail "WhisperKit in the Release link inputs" "spike-only code in Release link inputs" \
  env ZCLACK_LINKFILELIST="$WORK/whisper.LinkFileList" "$PRIVACY" "$APP"
expect_fail "missing link file list" "link file list not found" \
  env ZCLACK_LINKFILELIST="$WORK/does-not-exist.LinkFileList" "$PRIVACY" "$APP"

for dir in no-run no-enforce shared-clipboard shared-general unlocal-helper; do cp -R "$ROOT/App/Sources" "$WORK/$dir"; done
sed -i '' 's|^\([[:space:]]*\)AppBootstrap\.run()|\1// AppBootstrap.run()|' "$WORK/no-run/ZclackApp.swift"
sed -i '' 's|^\([[:space:]]*\)FluidOffline\.enforce()|\1/* FluidOffline.enforce() */|' "$WORK/no-enforce/AppBootstrap.swift"
expect_fail "ZclackApp no longer calls AppBootstrap.run()" "does not call AppBootstrap.run" \
  env ZCLACK_APP_SOURCES="$WORK/no-run" "$PRIVACY" "$APP"
expect_fail "AppBootstrap no longer calls FluidOffline.enforce()" "does not call FluidOffline.enforce" \
  env ZCLACK_APP_SOURCES="$WORK/no-enforce" "$PRIVACY" "$APP"
printf '\nfunc leak(_ p: NSPasteboard) {\n    p.clearContents()\n}\n' >>"$WORK/shared-clipboard/Dictation/AppModel.swift"
printf '\nfunc leak() {\n    NSPasteboard.general.setString("x", forType: .string)\n}\n' >>"$WORK/shared-general/Dictation/AppModel.swift"
sed -i '' 's|prepareForNewContents(with: .currentHostOnly)|prepareForNewContents(with: [])|' "$WORK/unlocal-helper/Dictation/LocalPasteboard.swift"
expect_fail "a pasteboard write that bypasses writeLocal" "pasteboard write outside writeLocal: Dictation/AppModel.swift" \
  env ZCLACK_APP_SOURCES="$WORK/shared-clipboard" "$PRIVACY" "$APP"
expect_fail "NSPasteboard.general.setString outside writeLocal" "pasteboard write outside writeLocal: Dictation/AppModel.swift" \
  env ZCLACK_APP_SOURCES="$WORK/shared-general" "$PRIVACY" "$APP"
expect_fail "writeLocal no longer current-host-only" "no longer prepares current-host-only" \
  env ZCLACK_APP_SOURCES="$WORK/unlocal-helper" "$PRIVACY" "$APP"

section "privacy: history never syncs"
expect_pass "the real sources keep every store local" "local stores never sync" \
  env ZCLACK_APP_SOURCES="$ROOT/App/Sources" "$PRIVACY" "$APP"
SYNC_CASES="synced-history string-none comment-none container-default container-inferred container-typed container-returned regex-quote regex-extended modifier exported-import ck-container no-config"
for dir in $SYNC_CASES; do cp -R "$ROOT/App/Sources" "$WORK/$dir"; done
# The history store's configuration syncing to a private database, split over two lines.
perl -0pi -e 's/cloudKitDatabase: \.none\)/cloudKitDatabase: .private(\n                "iCloud.x"))/' \
  "$WORK/synced-history/History/HistoryStore.swift"
grep -q 'iCloud.x' "$WORK/synced-history/History/HistoryStore.swift" \
  || { echo "FAIL  could not plant .private in HistoryStore.swift"; exit 1; }
printf 'import SwiftData\nlet c = ModelConfiguration("cloudKitDatabase: .none", url: URL(filePath: "/tmp/x"))\n' \
  >"$WORK/string-none/Planted.swift"
printf 'import SwiftData\nlet c = ModelConfiguration(url: URL(filePath: "/tmp/x")) // cloudKitDatabase: .none\n' \
  >"$WORK/comment-none/Planted.swift"
printf 'import SwiftData\nlet c = try! ModelContainer(for: HistoryEntry.self)\n' >"$WORK/container-default/Planted.swift"
printf 'import SwiftData\nlet c = try! ModelContainer(\n    for: Schema([HistoryEntry.self]),\n    configurations: .init(url: URL(filePath: "/tmp/x")))\n' \
  >"$WORK/container-inferred/Planted.swift"
printf 'import SwiftData\nlet c: ModelContainer = try! .init(for: HistoryEntry.self)\n' >"$WORK/container-typed/Planted.swift"
printf 'import SwiftData\nfunc make() throws -> ModelContainer {\n    try .init(\n        for: HistoryEntry.self)\n}\n' \
  >"$WORK/container-returned/Planted.swift"
# A quote in a regex literal must not make the code after it look like a string.
printf 'import SwiftData\nlet q = /"/; let c = try! ModelContainer(for: HistoryEntry.self); let r = /"/\n' \
  >"$WORK/regex-quote/Planted.swift"
printf 'import SwiftData\nlet q = #/a"""(//b/#\nlet c = try! ModelContainer(for: HistoryEntry.self)\nlet r = #/"""/#\n' \
  >"$WORK/regex-extended/Planted.swift"
printf 'import SwiftUI\nimport SwiftData\nstruct V: View { var body: some View { Text("x").modelContainer(for: HistoryEntry.self) } }\n' \
  >"$WORK/modifier/Planted.swift"
printf '@_exported import CloudKit\n' >"$WORK/exported-import/Planted.swift"
printf 'import CoreData\nlet c = NSPersistentCloudKitContainer(name: "x")\n' >"$WORK/ck-container/Planted.swift"
# SwiftData imported, but the store's configuration is gone (renamed type, say).
perl -0pi -e 's/ModelConfiguration\(\n/makeConfiguration(\n/' "$WORK/no-config/History/HistoryStore.swift"
grep -q 'makeConfiguration(' "$WORK/no-config/History/HistoryStore.swift" \
  || { echo "FAIL  could not remove the configuration from HistoryStore.swift"; exit 1; }
expect_fail "store configuration syncing to iCloud (multi-line .private)" \
  "ModelConfiguration without cloudKitDatabase: .none: History/HistoryStore.swift" \
  env ZCLACK_APP_SOURCES="$WORK/synced-history" "$PRIVACY" "$APP"
expect_fail "cloudKitDatabase: .none only inside a string" "ModelConfiguration without cloudKitDatabase: .none: Planted.swift" \
  env ZCLACK_APP_SOURCES="$WORK/string-none" "$PRIVACY" "$APP"
expect_fail "cloudKitDatabase: .none only in a comment" "ModelConfiguration without cloudKitDatabase: .none: Planted.swift" \
  env ZCLACK_APP_SOURCES="$WORK/comment-none" "$PRIVACY" "$APP"
expect_fail "ModelContainer(for:) with its default configuration" "ModelContainer without configurations: Planted.swift" \
  env ZCLACK_APP_SOURCES="$WORK/container-default" "$PRIVACY" "$APP"
expect_fail "ModelContainer with an inferred .init configuration" \
  "ModelContainer configuration without cloudKitDatabase: .none: Planted.swift" \
  env ZCLACK_APP_SOURCES="$WORK/container-inferred" "$PRIVACY" "$APP"
expect_fail "a ModelContainer variable set with .init(for:)" "ModelContainer without configurations: Planted.swift:2" \
  env ZCLACK_APP_SOURCES="$WORK/container-typed" "$PRIVACY" "$APP"
expect_fail "a ModelContainer returned as .init(for:)" "ModelContainer without configurations: Planted.swift:3" \
  env ZCLACK_APP_SOURCES="$WORK/container-returned" "$PRIVACY" "$APP"
expect_fail "a container between regex literals with a quote" "ModelContainer without configurations: Planted.swift:2" \
  env ZCLACK_APP_SOURCES="$WORK/regex-quote" "$PRIVACY" "$APP"
expect_fail "a container between extended regex literals with quotes" "ModelContainer without configurations: Planted.swift:3" \
  env ZCLACK_APP_SOURCES="$WORK/regex-extended" "$PRIVACY" "$APP"
expect_fail "SwiftUI .modelContainer(for:)" "modelContainer modifier" \
  env ZCLACK_APP_SOURCES="$WORK/modifier" "$PRIVACY" "$APP"
expect_fail "@_exported import CloudKit" "CloudKit imported: Planted.swift" \
  env ZCLACK_APP_SOURCES="$WORK/exported-import" "$PRIVACY" "$APP"
expect_fail "NSPersistentCloudKitContainer" "CloudKit API used: Planted.swift" \
  env ZCLACK_APP_SOURCES="$WORK/ck-container" "$PRIVACY" "$APP"
expect_fail "SwiftData without any ModelConfiguration" "imports SwiftData but no ModelConfiguration" \
  env ZCLACK_APP_SOURCES="$WORK/no-config" "$PRIVACY" "$APP"

sed 's/productName = AppleIntelligenceEngine;/productName = ZclackCore;/' "$PBXPROJ" >"$WORK/missing-ai.pbxproj"
expect_fail "Apple Intelligence product missing from the project" "expected package product: AppleIntelligenceEngine" \
  env ZCLACK_PBXPROJ="$WORK/missing-ai.pbxproj" "$PRIVACY" "$APP"

section "privacy: on-device AI"
cp -R "$ROOT/App/Sources" "$WORK/cloud-src"
printf 'let model = PrivateCloudComputeLanguageModel()\n' >"$WORK/cloud-src/PlantedCloud.swift"
expect_fail "source names Private Cloud Compute" "Private Cloud Compute referenced in sources" \
  env ZCLACK_CLOUD_SCAN_ROOTS="$WORK/cloud-src" "$PRIVACY" "$APP"
expect_fail "missing source scan root" "cannot scan sources for Private Cloud Compute" \
  env ZCLACK_CLOUD_SCAN_ROOTS="$ROOT/App/Sources $WORK/no-such-sources" "$PRIVACY" "$APP"
mkdir "$WORK/unreadable-src"
printf 'let model = PrivateCloudComputeLanguageModel()\n' >"$WORK/unreadable-src/Hidden.swift"
chmod 000 "$WORK/unreadable-src"
expect_fail "unreadable source scan root" "cannot scan sources for Private Cloud Compute" \
  env ZCLACK_CLOUD_SCAN_ROOTS="$ROOT/App/Sources $WORK/unreadable-src" "$PRIVACY" "$APP"
settle
chmod 755 "$WORK/unreadable-src"

section "privacy: the typing promise, in the source"
# plant <directory> <file> <source line>
plant() { mkdir -p "$WORK/$1"; printf '%s\n' "$3" >>"$WORK/$1/$2.swift"; }
cp -R "$ROOT/App/Sources" "$WORK/keys-src"
plant keys-src Tap 'let tap = CGEvent.tapCreate(tap: .cgSessionEventTap)'
plant keys-src CTap 'let tap = CGEventTapCreateForPid(1)'
plant keys-src Global 'let m = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { _ in }'
plant keys-src HID 'let hid = IOHIDManagerCreate(nil, 0)'
plant keys-src HIDSystem 'let hid = IOHIDEventSystemClientCreate(nil)'
plant keys-src Listen 'let ok = CGRequestListenEventAccess()'
plant keys-src Preflight 'let ok = CGPreflightListenEventAccess()'
plant keys-src KeyState $'let down = CGEventSource\n    .keyState(.hidSystemState, key: 0)'
plant keys-src CKeyState 'let down = CGEventSourceKeyState(.hidSystemState, 0)'
plant keys-src Keys 'func f() { var map = KeyMap(); GetKeys(&map) }'
plant keys-src Carbon 'let target = GetEventMonitorTarget()'
plant keys-src Observer 'var observer: AXObserver?'
plant keys-src Element 'let other = AXUIElementCreateSystemWide()'
plant keys-src Windows 'let list = CGWindowListCopyWindowInfo(.optionAll, 0)'
plant keys-src Capture 'import ScreenCaptureKit'
# The shortcut recorder's exception is that one file, not its folder.
plant keys-src Settings/Other 'let m = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { $0 }'
key() { echo "key-watching API: $1.swift:"; }
other() { echo "API that reads other apps: $1.swift:"; }
expect_each \
  "an event tap (tapCreate)" "$(key Tap)" \
  "an event tap (CGEventTapCreate…)" "$(key CTap)" \
  "a global event monitor" "$(key Global)" \
  "IOHIDManager" "$(key HID)" \
  "IOHIDEventSystem" "$(key HIDSystem)" \
  "CGRequestListenEventAccess" "$(key Listen)" \
  "CGPreflightListenEventAccess" "$(key Preflight)" \
  "CGEventSource.keyState, over two lines" "$(key KeyState)" \
  "CGEventSourceKeyState" "$(key CKeyState)" \
  "GetKeys" "$(key Keys)" \
  "Carbon's monitor of other apps' events" "$(key Carbon)" \
  "AXObserver" "$(other Observer)" \
  "AXUIElement" "$(other Element)" \
  "the list of other apps' windows" "$(other Windows)" \
  "screen capture" "$(other Capture)" \
  "a local event monitor outside ShortcutRecorder.swift" "local event monitor outside .*: Settings/Other.swift:" \
  -- env ZCLACK_APP_SOURCES="$WORK/keys-src" "$PRIVACY" "$APP"
for dir in "$ROOT"/Packages/*/Sources; do
  package="$(basename "$(dirname "$dir")")"
  mkdir -p "$WORK/keys-packages/$package"; cp -R "$dir" "$WORK/keys-packages/$package/Sources"
done
LINKED="ZclackCore/Sources/ZclackCore ZclackCore/Sources/ZclackAudio ZclackEngines/Sources/AppleSpeechEngine
  ZclackEngines/Sources/FluidAudioEngine ZclackEngines/Sources/AppleIntelligenceEngine"
wanted=()
for target in $LINKED; do
  plant "keys-packages/$target" Planted 'let tap = CGEvent.tapCreate()'
  wanted+=("an event tap in the linked package source ${target##*/}" "key-watching API: $target/Planted.swift:1")
done
expect_each "${wanted[@]}" -- env ZCLACK_PACKAGES="$WORK/keys-packages" "$PRIVACY" "$APP"
expect_fail "a linked package's sources missing" "no Swift sources under .*ZclackAudio" \
  env ZCLACK_PACKAGES="$WORK/no-packages" "$PRIVACY" "$APP"
section "privacy: only ErrorLog writes a log"
cp -R "$ROOT/App/Sources" "$WORK/log-src"
plant log-src Print 'func f(_ text: String) { print(text) }'
plant log-src Debug 'func f(_ text: String) { debugPrint(text) }'
plant log-src Dump 'func f(_ text: String) { dump(text) }'
plant log-src Logger 'let log = Logger(subsystem: "a", category: "b")'
plant log-src OSLogCall 'func f() { os_log("x") }'
plant log-src NSLogCall 'func f() { NSLog("x") }'
plant log-src Store 'var store: OSLogStore?'
plant log-src Stderr 'let out = FileHandle.standardError'
plant log-src CPrint 'func f() { fputs("x", stderr) }'
# The exception is that one file.
plant log-src Diagnostics/Other 'func f() { print("x") }'
logs() { echo "logging outside .*: $1.swift:"; }
expect_each \
  "print" "$(logs Print)" \
  "debugPrint" "$(logs Debug)" \
  "dump" "$(logs Dump)" \
  "a Logger" "$(logs Logger)" \
  "os_log" "$(logs OSLogCall)" \
  "NSLog" "$(logs NSLogCall)" \
  "OSLogStore" "$(logs Store)" \
  "standard error" "$(logs Stderr)" \
  "fputs" "$(logs CPrint)" \
  "logging beside ErrorLog.swift" "$(logs Diagnostics/Other)" \
  -- env ZCLACK_APP_SOURCES="$WORK/log-src" "$PRIVACY" "$APP"
plant keys-packages/ZclackCore/Sources/ZclackCore Logged 'func f() { print("x") }'
expect_fail "logging in a linked package" "logging outside .*: ZclackCore/Sources/ZclackCore/Logged.swift:1" \
  env ZCLACK_PACKAGES="$WORK/keys-packages" "$PRIVACY" "$APP"

cp -R "$ROOT/App/Sources" "$WORK/keys-words"
plant keys-words Words $'// CGEvent.tapCreate\nlet s = "AXUIElement, GetKeys" /* addGlobalMonitorForEvents */'
expect_pass "key APIs named only in comments and strings" "no source watches keys" \
  env ZCLACK_APP_SOURCES="$WORK/keys-words" "$PRIVACY" "$APP"

section "verify-app.sh, the check that needs only the app"
# Run as a download would be: copied somewhere on its own, with no developer tools to call.
mkdir "$WORK/alone"; cp "$ROOT/Tools/verify-app.sh" "$WORK/alone/verify-app.sh"
VERIFY=(env -i HOME="$HOME" PATH=/usr/bin:/bin:/usr/sbin:/sbin DEVELOPER_DIR=/nonexistent /bin/bash "$WORK/alone/verify-app.sh")
expect_pass "the clean app, downloaded script alone, no developer tools" "no key-watching APIs" "${VERIFY[@]}" "$APP"
copy_app Altered
echo >>"$WORK/Altered.app/Contents/Resources/PRIVACY.md"
expect_fail "a file changed after signing" "code signature invalid" "${VERIFY[@]}" "$WORK/Altered.app"
expect_fail "hardened runtime off" "hardened runtime not enabled" "${VERIFY[@]}" "$WORK/NoRuntime.app"
expect_fail "an extra entitlement" "not allowed: com.apple.security.network.client" "${VERIFY[@]}" "$WORK/NetClient.app"
expect_fail "a missing entitlement" "app-sandbox must be true" "${VERIFY[@]}" "$WORK/NoSandbox.app"
expect_fail "other code in the app" "nested code: Mach-O Contents/Helpers/tool" "${VERIFY[@]}" "$WORK/Nested.app"
printf 'void planted(void){}\n' >"$WORK/lib.c"
printf 'void planted(void);\nint main(void){planted();return 0;}\n' >"$WORK/uses-lib.c"
xcrun clang -dynamiclib -install_name /usr/local/lib/libplanted.dylib "$WORK/lib.c" -o "$WORK/libplanted.dylib"
xcrun clang "$WORK/uses-lib.c" "$WORK/libplanted.dylib" -o "$WORK/uses-lib"
rename_exe OwnLibrary "$WORK/uses-lib"
expect_fail "a library that is not part of macOS" "non-system libraries linked \(arm64\): /usr/local/lib/libplanted.dylib" \
  "${VERIFY[@]}" "$WORK/OwnLibrary.app"
expect_fail "a reference to Private Cloud Compute" "executable references Private Cloud Compute \(arm64\)" \
  "${VERIFY[@]}" "$WORK/RenamedCloud.app"
expect_fail "Private Cloud Compute in a string only" "executable contains the string PrivateCloudCompute" \
  "${VERIFY[@]}" "$WORK/CloudString.app"

# A real program that watches keys: each API as an import, the monitor as a selector, and one
# more API only named, as dlsym would be given it.
KEY_APIS="CGEventTapCreate IOHIDManagerCreate IOHIDEventSystemClientCreate CGRequestListenEventAccess
  CGPreflightListenEventAccess CGEventSourceKeyState GetKeys GetEventMonitorTarget AXObserverCreate
  AXUIElementCreateSystemWide CGWindowListCopyWindowInfo"
{ echo '#import <Foundation/Foundation.h>'
  echo '@interface NSEvent : NSObject + (id)addGlobalMonitorForEventsMatchingMask:(long)m handler:(id)h; @end'
  for api in $KEY_APIS; do echo "extern void $api(void);"; done
  echo 'int main(void){'
  for api in $KEY_APIS; do echo "$api();"; done
  echo 'puts("CGEventTapCreateForPid"); [NSEvent addGlobalMonitorForEventsMatchingMask:0 handler:nil]; return 0;}'
} >"$WORK/keys.m"
xcrun clang -fobjc-arc -framework Foundation -Wl,-undefined,dynamic_lookup "$WORK/keys.m" -o "$WORK/keys" 2>"$WORK/keys.err" \
  || { cat "$WORK/keys.err"; echo "FAIL  cannot build the key-watching stub"; exit 1; }
rename_exe Watches "$WORK/keys"
wanted=()
for api in $KEY_APIS; do wanted+=("the app imports $api" "key-watching API \(arm64\): executable imports _$api\$"); done
expect_each "${wanted[@]}" \
  "the app names an event tap in a string" "executable names CGEventTapCreateForPid in a string" \
  "the app has the global monitor's selector" "selector of the global event monitor" \
  -- "${VERIFY[@]}" "$WORK/Watches.app"
expect_fail "check-privacy.sh reports a key-watching app too" "executable imports _CGEventTapCreate" \
  "$PRIVACY" "$WORK/Watches.app"
# Only the second architecture is wrong.
xcrun clang -arch x86_64 -framework Foundation -Wl,-undefined,dynamic_lookup "$WORK/keys.m" -fobjc-arc -o "$WORK/keys-intel" 2>"$WORK/keys.err" \
  || { cat "$WORK/keys.err"; echo "FAIL  cannot build the x86_64 stub"; exit 1; }
xcrun lipo -create "$APP/Contents/MacOS/Zclack" "$WORK/keys-intel" -output "$WORK/universal" 2>"$WORK/keys.err" \
  || { cat "$WORK/keys.err"; echo "FAIL  cannot build the universal stub"; exit 1; }
rename_exe Universal "$WORK/universal"
expect_fail "key watching in one architecture of two" "key-watching API \(x86_64\)" "${VERIFY[@]}" "$WORK/Universal.app"

# The same names with the symbol and string tables zeroed: only the bind opcodes still hold them,
# after a flag byte instead of a NUL.
xcrun clang -fobjc-arc -framework Foundation -Wl,-no_fixup_chains -Wl,-undefined,dynamic_lookup "$WORK/keys.m" \
  -o "$WORK/keys-hidden" 2>"$WORK/keys.err" || { cat "$WORK/keys.err"; echo "FAIL  cannot build the hidden stub"; exit 1; }
perl -e 'open(F, "+<", shift) or die; binmode F; local $/; my $d = <F>; my $at = 32;
  for (1 .. unpack("x16 V", $d)) { my ($cmd, $size, $so, $n, $to, $len) = unpack("x$at V6", $d);
    if ($cmd == 2) { substr($d, $so, 16 * $n) = "\0" x (16 * $n); substr($d, $to, $len) = "\0" x $len } $at += $size }
  seek F, 0, 0; print F $d' "$WORK/keys-hidden"
rename_exe Hidden "$WORK/keys-hidden"
expect_each \
  "imports named only in the bind opcodes" "executable names CGEventTapCreate in a string" \
  "an emptied symbol table" "symbol table empty or not as the load commands say \(arm64\)" \
  -- "${VERIFY[@]}" "$WORK/Hidden.app"

# Two arm64 slices, of subtype 0 and 1, each signed; only the second has network access.
cp "$WORK/tool" "$WORK/tool-v8"
printf '\001' | dd of="$WORK/tool-v8" bs=1 seek=8 conv=notrunc 2>/dev/null
xcrun lipo -create "$WORK/tool" "$WORK/tool-v8" -output "$WORK/two-arm" 2>"$WORK/keys.err" \
  || { cat "$WORK/keys.err"; echo "FAIL  cannot build the two-slice stub"; exit 1; }
rename_exe TwoSlices "$WORK/two-arm"
rename_exe TwoBad "$WORK/two-arm"
sign --options runtime --entitlements "$WORK/NetClient.entitlements" "$WORK/TwoBad.app"
# join <good> <bad> <out> <same>: a universal file of the good first slice and the bad second one.
# With "same", the second is given the first one's subtype.
python3 -I - "$WORK/TwoSlices.app/Contents/MacOS/Renamed" "$WORK/TwoBad.app/Contents/MacOS/Renamed" \
  "$WORK/TwoSlices.app/Contents/MacOS/Renamed" "$WORK/same-arm" <<'PY'
import struct, sys
def slices(path):
    d = open(path, "rb").read()
    out = []
    for i in range(struct.unpack_from(">I", d, 4)[0]):
        cpu, sub, offset, size, _ = struct.unpack_from(">5I", d, 8 + 20 * i)
        out.append((cpu, sub, d[offset:offset + size]))
    return out
def write(path, parts):
    head, body, at = struct.pack(">2I", 0xcafebabe, len(parts)), b"", 16384
    for cpu, sub, data in parts:
        head += struct.pack(">5I", cpu, sub, at, len(data), 14)
        room = (len(data) + 16383) // 16384 * 16384
        body += data.ljust(room, b"\0")
        at += room
    open(path, "wb").write(head.ljust(16384, b"\0") + body)
good, bad = slices(sys.argv[1]), slices(sys.argv[2])
write(sys.argv[3], [good[0], bad[1]])
write(sys.argv[4], [good[0], good[0]])
PY
expect_fail "network access in a second arm64 slice" "not allowed: com.apple.security.network.client = true \(arm64/1\)" \
  "${VERIFY[@]}" "$WORK/TwoSlices.app"
copy_app SameSlices
cp "$WORK/same-arm" "$WORK/SameSlices.app/Contents/MacOS/Zclack"
expect_fail "two slices with the same type and subtype" "two slices that cannot be told apart" \
  "${VERIFY[@]}" "$WORK/SameSlices.app"

section "licenses"
REGISTER="$ROOT/THIRD_PARTY_LICENSES.md"
# A workspace state with only a local package, so each case below controls the remote set.
cat >"$WORK/local-only.json" <<'JSON'
{ "object": { "dependencies": [
  { "packageRef": { "identity": "zclackcore", "kind": "fileSystem", "location": "/tmp/ZclackCore", "name": "ZclackCore" } }
] }, "version": 7 }
JSON
resolved_v3() {  # resolved_v3 <file> <version> <location>...
  local out="$1" version="$2"; shift 2
  { echo '{ "pins" : ['
    local sep=""
    for loc in "$@"; do
      printf '%s{ "identity" : "x", "kind" : "remoteSourceControl", "location" : "%s", "state" : { "revision" : "0", "version" : "%s" } }\n' "$sep" "$loc" "$version"
      sep=","
    done
    echo '], "version" : 3 }'; } >"$out"
}
licenses_with() {  # licenses_with <resolved files (colon-separated)> <workspace state> <register>
  ZCLACK_RESOLVED_FILES="$1" ZCLACK_WORKSPACE_STATE="$2" "$LICENSES" "$3"
}

# The versions the project really uses, so an update of a package doesn't break these cases.
pinned() {
  python3 -I -c 'import json, sys
print(next(p["state"]["version"] for p in json.load(open(sys.argv[1]))["pins"] if p["identity"] == sys.argv[2]))' \
    "$ROOT/Packages/ZclackEngines/Package.resolved" "$1"
}
FLUID="$(pinned fluidaudio)"

grep -vi "fluidinference/fluidaudio" "$REGISTER" >"$WORK/no-fluid.md"
expect_fail "unlisted package (real inputs)" "github.com/fluidinference/fluidaudio has no row" "$LICENSES" "$WORK/no-fluid.md"

resolved_v3 "$WORK/git-slash.resolved" "$FLUID" "https://github.com/FluidInference/FluidAudio.git/"
expect_pass "URL ending in .git/ matches its register row" "github.com/fluidinference/fluidaudio" \
  licenses_with "$WORK/git-slash.resolved" "$WORK/local-only.json" "$REGISTER"
expect_fail "URL ending in .git/ with no register row" "github.com/fluidinference/fluidaudio has no row" \
  licenses_with "$WORK/git-slash.resolved" "$WORK/local-only.json" "$WORK/no-fluid.md"

resolved_v3 "$WORK/ssh.resolved" "$(pinned swift-argument-parser)" "git@github.com:apple/swift-argument-parser.git"
expect_pass "SSH URL matches its register row" "github.com/apple/swift-argument-parser" \
  licenses_with "$WORK/ssh.resolved" "$WORK/local-only.json" "$REGISTER"
resolved_v3 "$WORK/ssh-unlisted.resolved" 1.0.0 "git@github.com:example/unlisted.git"
expect_fail "SSH URL with no register row" "github.com/example/unlisted has no row" \
  licenses_with "$WORK/ssh-unlisted.resolved" "$WORK/local-only.json" "$REGISTER"

resolved_v3 "$WORK/whisperkit.resolved" 1.0.0 "https://github.com/argmaxinc/WhisperKit.git"
expect_fail "argmaxinc/WhisperKit not matched by argmaxinc/whisperkit-coreml text" "github.com/argmaxinc/whisperkit has no row" \
  licenses_with "$WORK/whisperkit.resolved" "$WORK/local-only.json" "$REGISTER"

resolved_v3 "$WORK/updated.resolved" "$FLUID.1" "https://github.com/FluidInference/FluidAudio.git"
expect_fail "a package updated without its register row" "fluidaudio is at $FLUID.1, but its row .* names another version" \
  licenses_with "$WORK/updated.resolved" "$WORK/local-only.json" "$REGISTER"
resolved_v3 "$WORK/no-version.resolved" "" "https://github.com/FluidInference/FluidAudio.git"
sed -i '' 's/"revision" : "0", //' "$WORK/no-version.resolved"
expect_fail "a package without a version" "fluidaudio has no version or revision" \
  licenses_with "$WORK/no-version.resolved" "$WORK/local-only.json" "$REGISTER"

cat >"$WORK/v1.resolved" <<'JSON'
{ "object": { "pins": [
  { "package": "Unlisted", "repositoryURL": "https://github.com/example/unlisted-v1.git", "state": { "revision": "0" } },
  { "package": "FluidAudio", "repositoryURL": "https://github.com/FluidInference/FluidAudio.git", "state": { "revision": "0" } }
] }, "version": 1 }
JSON
expect_fail "v1 Package.resolved with an unlisted package" "github.com/example/unlisted-v1 has no row" \
  licenses_with "$WORK/v1.resolved" "$WORK/local-only.json" "$REGISTER"

echo '{ "pins": [], "version": 99 }' >"$WORK/v99.resolved"
expect_fail "unknown Package.resolved format" "unknown Package.resolved format" \
  licenses_with "$WORK/v99.resolved" "$WORK/local-only.json" "$REGISTER"

expect_fail "no resolved inputs" "no remote packages found" \
  licenses_with "" "$WORK/local-only.json" "$REGISTER"

expect_fail "app workspace state missing" "workspace-state.json not found; run Tools/ci/build-app.sh" \
  licenses_with "$WORK/git-slash.resolved" "$WORK/absent/workspace-state.json" "$REGISTER"

cat >"$WORK/app-unlisted.json" <<'JSON'
{ "object": { "dependencies": [
  { "packageRef": { "identity": "unlisted", "kind": "remoteSourceControl", "location": "https://github.com/example/app-only.git", "name": "Unlisted" } }
] }, "version": 7 }
JSON
expect_fail "unlisted package in the app's own resolution" "github.com/example/app-only has no row" \
  licenses_with "" "$WORK/app-unlisted.json" "$REGISTER"

section "privacy: bundled models"
MODEL_FILE="$(awk 'NR==1{print $2}' "$ROOT/Tools/models/models.sha256")"
copy_app ModelTampered
printf 'x' >>"$WORK/ModelTampered.app/Contents/Resources/$MODEL_FILE"
sign --options runtime --entitlements "$WORK/base.entitlements" "$WORK/ModelTampered.app"
expect_fail "bundled model file altered" "bundled model hash mismatch" "$PRIVACY" "$WORK/ModelTampered.app"
copy_app ModelExtra
echo extra >"$WORK/ModelExtra.app/Contents/Resources/Models/extra.bin"
sign --options runtime --entitlements "$WORK/base.entitlements" "$WORK/ModelExtra.app"
expect_fail "extra file among bundled models" "bundled model files differ from the manifest" "$PRIVACY" "$WORK/ModelExtra.app"
copy_app ModelSymlink
ln -s "$(basename "$MODEL_FILE")" "$WORK/ModelSymlink.app/Contents/Resources/Models/planted-link"
sign --options runtime --entitlements "$WORK/base.entitlements" "$WORK/ModelSymlink.app"
expect_fail "symlink among bundled models" "nested code: symlink Contents/Resources/Models/planted-link" "$PRIVACY" "$WORK/ModelSymlink.app"
copy_app ModelExec
chmod +x "$WORK/ModelExec.app/Contents/Resources/$MODEL_FILE"
sign --options runtime --entitlements "$WORK/base.entitlements" "$WORK/ModelExec.app"
expect_fail "executable bit on a bundled model file" "nested code: executable file Contents/Resources/$MODEL_FILE" "$PRIVACY" "$WORK/ModelExec.app"
copy_app ModelDSStore
: >"$WORK/ModelDSStore.app/Contents/Resources/Models/.DS_Store"
sign --options runtime --entitlements "$WORK/base.entitlements" "$WORK/ModelDSStore.app"
expect_fail ".DS_Store among bundled models" "bundled model files differ from the manifest" "$PRIVACY" "$WORK/ModelDSStore.app"
copy_app ModelMissing
rm -rf "$WORK/ModelMissing.app/Contents/Resources/Models"
sign --options runtime --entitlements "$WORK/base.entitlements" "$WORK/ModelMissing.app"
expect_fail "bundled models removed" "bundled models missing" "$PRIVACY" "$WORK/ModelMissing.app"
printf '' >"$WORK/empty.sha256"
expect_fail "empty model manifest" "model manifest missing or empty" env ZCLACK_MODELS_MANIFEST="$WORK/empty.sha256" "$PRIVACY" "$APP"

section "privacy: import manifest"
copy_app ImportManifestAltered
echo "0000000000000000000000000000000000000000000000000000000000000000  Models/other-model/weights.bin" \
  >>"$WORK/ImportManifestAltered.app/Contents/Resources/models.sha256"
sign --options runtime --entitlements "$WORK/base.entitlements" "$WORK/ImportManifestAltered.app"
expect_fail "import checksums in the app differ from Tools/models" "import manifest in the app differs from Tools/models/models.sha256" \
  "$PRIVACY" "$WORK/ImportManifestAltered.app"
copy_app ImportIdentitiesMissing
rm "$WORK/ImportIdentitiesMissing.app/Contents/Resources/models.json"
sign --options runtime --entitlements "$WORK/base.entitlements" "$WORK/ImportIdentitiesMissing.app"
expect_fail "model identities missing from the app" "import manifest missing from the app: Contents/Resources/models.json" \
  "$PRIVACY" "$WORK/ImportIdentitiesMissing.app"
sed 's/"Silero VAD"/"Silero VAD 2"/' "$ROOT/Tools/models/models.json" >"$WORK/renamed-models.json"
expect_fail "published model identities differ from the app's" "import manifest in the app differs from .*models.json" \
  env ZCLACK_MODELS_IDENTITIES="$WORK/renamed-models.json" "$PRIVACY" "$APP"

section "verify-app.sh: the bundled models"
expect_fail "a model file that differs from the app's own list" "bundled model hash mismatch against the fingerprints inside" \
  "${VERIFY[@]}" "$WORK/ModelTampered.app"
sed '1s/^./0/' "$ROOT/Tools/models/models.sha256" >"$WORK/other.sha256"
cmp -s "$ROOT/Tools/models/models.sha256" "$WORK/other.sha256" && sed '1s/^./1/' "$ROOT/Tools/models/models.sha256" >"$WORK/other.sha256"
expect_fail "models that differ from the published list" "bundled model hash mismatch against $WORK/other.sha256" \
  "${VERIFY[@]}" "$APP" "$WORK/other.sha256"

section "licenses: importable models"
grep -v "Silero VAD weights" "$REGISTER" >"$WORK/no-silero.md"
expect_fail "importable model without a register row" "importable model Silero VAD has no row" "$LICENSES" "$WORK/no-silero.md"
python3 -I - "$ROOT/Tools/models/models.json" "$WORK/extra-model.json" "$WORK/wrong-license.json" <<'PY'
import json, sys
models = json.load(open(sys.argv[1]))
extra = json.loads(json.dumps(models))
extra["models"].append({"id": "whisper-large-v3", "displayName": "Whisper Large v3", "role": "speech", "license": "MIT"})
json.dump(extra, open(sys.argv[2], "w"))
wrong = json.loads(json.dumps(models))
for m in wrong["models"]:
    if m["id"] == "silero-vad":
        m["license"] = "Apache-2.0"
json.dump(wrong, open(sys.argv[3], "w"))
PY
expect_fail "unregistered model added to the import manifest" "importable model Whisper Large v3 has no row" \
  env ZCLACK_MODELS_IDENTITIES="$WORK/extra-model.json" "$LICENSES"
expect_fail "importable model registered under another license" "register row does not name its license Apache-2.0" \
  env ZCLACK_MODELS_IDENTITIES="$WORK/wrong-license.json" "$LICENSES"

section "model staging"
STAGE="$ROOT/Tools/models/stage-models.sh"
MODEL_SRC="${ZCLACK_MODELS:-$HOME/Library/Application Support/zclack-spike}"
if [[ ! -d "$MODEL_SRC/Models" ]]; then
  echo "FAIL  model source not found for staging self-test: $MODEL_SRC"; FAIL=1
else
  cp -Rc "$MODEL_SRC" "$WORK/model-src"
  printf 'x' >>"$WORK/model-src/$MODEL_FILE"
  if ZCLACK_STAGING_DIR="$WORK/stage-bad" "$STAGE" "$WORK/model-src" >"$WORK/out" 2>&1; then
    echo "FAIL  staging did not catch: altered source model"; sed 's/^/      /' "$WORK/out"; FAIL=1
  elif ! grep -q "hash mismatch" "$WORK/out"; then
    echo "FAIL  staging failed, but not with a hash mismatch for: altered source model"; sed 's/^/      /' "$WORK/out"; FAIL=1
  else
    echo "PASS  caught: staging rejects an altered source model"
  fi
  mkdir -p "$WORK/stage-stale/Models/old-model"
  : >"$WORK/stage-stale/Models/old-model/x"
  : >"$WORK/stage-stale/Models/.DS_Store"
  if ! ZCLACK_STAGING_DIR="$WORK/stage-stale" "$STAGE" >"$WORK/out" 2>&1; then
    echo "FAIL  staging should succeed over stale content"; sed 's/^/      /' "$WORK/out"; FAIL=1
  elif [[ -e "$WORK/stage-stale/Models/old-model" || -e "$WORK/stage-stale/Models/.DS_Store" ]]; then
    echo "FAIL  staging left stale content in the staging folder"; FAIL=1
  else
    echo "PASS  passes: staging removes stale models and stray files"
  fi
fi

section "lint"
LINT="$ROOT/Tools/ci/lint.sh"
# planted <name>: a small clean repository at $WORK/<name>, to plant one violation in.
planted() {
  mkdir -p "$WORK/$1/docs"
  cp "$ROOT/.swift-format" "$WORK/$1/"
  printf 'let answer = 42\n' >"$WORK/$1/Good.swift"
  printf '#!/bin/bash\necho hello\n' >"$WORK/$1/good.sh"; chmod +x "$WORK/$1/good.sh"
  printf '# Title\n\n## A section\n\n[Guide](docs/guide.md#one-two) and [here](#a-section)\n' >"$WORK/$1/README.md"
  printf '# Guide\n\n## One, *two*\n' >"$WORK/$1/docs/guide.md"
  git -C "$WORK/$1" init --quiet
}
planted lint-clean
expect_pass "a clean repository passes the lint" "2 links between 2 Markdown files" "$LINT" "$WORK/lint-clean"
planted lint-swift; printf 'import Foundation\nimport AppKit\n' >"$WORK/lint-swift/Bad.swift"
expect_fail "Swift that breaks a rule" "Swift rules" "$LINT" "$WORK/lint-swift"
planted lint-script; printf '#!/bin/bash\nif true; then\n' >"$WORK/lint-script/bad.sh"; chmod +x "$WORK/lint-script/bad.sh"
expect_fail "a script with a syntax error" "script syntax: bad.sh" "$LINT" "$WORK/lint-script"
planted lint-mode; chmod -x "$WORK/lint-mode/good.sh"
expect_fail "a script that is not executable" "not executable: good.sh" "$LINT" "$WORK/lint-mode"
planted lint-space; printf 'let space = 1 \n' >"$WORK/lint-space/Space.swift"
expect_fail "whitespace at the end of a line" "whitespace at the end of a line" "$LINT" "$WORK/lint-space"
planted lint-conflict; printf '<<<<<<< HEAD\n' >>"$WORK/lint-conflict/docs/guide.md"
expect_fail "a conflict marker" "conflict markers" "$LINT" "$WORK/lint-conflict"
planted lint-link; printf '\n[Gone](docs/gone.md)\n' >>"$WORK/lint-link/README.md"
expect_fail "a link to a missing file" "link to a missing file: docs/gone.md" "$LINT" "$WORK/lint-link"
planted lint-section; printf '\n[Gone](docs/guide.md#three)\n' >>"$WORK/lint-section/README.md"
expect_fail "a link to a missing section" "link to a missing section: docs/guide.md#three" "$LINT" "$WORK/lint-section"
planted lint-image; printf '\n![Badge](https://example.com/badge.svg)\n' >>"$WORK/lint-image/README.md"
expect_fail "an image from another site" "image from another site" "$LINT" "$WORK/lint-image"

section "clean inputs"
expect_pass "clean app passes the privacy check" "no other entitlements" "$PRIVACY" "$APP"
expect_pass "clean app does not reference Private Cloud Compute" "does not reference Private Cloud Compute" "$PRIVACY" "$APP"
expect_pass "clean app's bundled models match the manifest" "bundled models match" "$PRIVACY" "$APP"
expect_pass "real inputs pass the license check" "github.com/fluidinference/fluidaudio" "$LICENSES"
expect_pass "importable models are registered" "importable model Parakeet TDT 0.6B v3 is registered under CC-BY-4.0" "$LICENSES"
expect_pass "clean app's import manifest matches Tools/models" "import manifest in the app matches Tools/models" "$PRIVACY" "$APP"

settle
exit $FAIL
