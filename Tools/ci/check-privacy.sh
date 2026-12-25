#!/usr/bin/env bash
# Verifies zclack's privacy guarantees on a built app (see PRIVACY.md, ADR-008).
# Usage: check-privacy.sh [path/to/Zclack.app]   (builds Release if no path is given)
# The checks of the app itself are Tools/verify-app.sh, which also runs without the repository.
# This script adds the ones that need the source code and the build.
# The link-input checks read the generated Zclack.xcodeproj and the Release build in
# build/DerivedData.noindex, so a source build (Tools/ci/build-app.sh) must exist even when a path
# is given. Test overrides: ZCLACK_PBXPROJ (project.pbxproj), ZCLACK_LINKFILELIST (one
# Zclack.LinkFileList), ZCLACK_APP_SOURCES (directory holding the App/Sources files), ZCLACK_PACKAGES
# (directory holding the package folders, for the key-watching check), ZCLACK_MODELS_MANIFEST (models.sha256),
# ZCLACK_MODELS_IDENTITIES (models.json),
# ZCLACK_CLOUD_SCAN_ROOTS (space-separated source directories scanned for Private Cloud Compute;
# each must exist and be readable).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
if [[ $# -ge 1 ]]; then APP="$1"; else APP="$("$ROOT/Tools/ci/build-app.sh")"; fi
FAIL=0
pass() { echo "PASS  $1"; }
fail() { echo "FAIL  $1"; FAIL=1; }
fatal() { echo "FAIL  $1"; exit 1; }

WORK="$(mktemp -d)"; trap 'rm -rf "$WORK"' EXIT

# The app itself: signature, hardened runtime, entitlements, no other code, only system libraries,
# no Private Cloud Compute, no key-watching APIs, and bundled models that match both the list
# inside the app and Tools/models/models.sha256 (spec §3.6).
MODELS_MANIFEST="${ZCLACK_MODELS_MANIFEST:-$ROOT/Tools/models/models.sha256}"
rc=0
ZCLACK_VERIFY_PART=1 "$ROOT/Tools/verify-app.sh" "$APP" "${MODELS_MANIFEST#"$PWD"/}" || rc=$?
case $rc in
  0) ;;
  1) FAIL=1 ;;
  *) exit 1 ;;  # the app could not be inspected, and verify-app.sh has said why
esac

# No WhisperKit symbols, in any architecture. verify-app.sh has read the executable already.
EXE_NAME="$(/usr/libexec/PlistBuddy -c "Print :CFBundleExecutable" "$APP/Contents/Info.plist")"
BIN="$APP/Contents/MacOS/$EXE_NAME"
ARCHS="$(xcrun lipo -archs "$BIN")" || fatal "cannot read architectures of $BIN"
[[ -n "$ARCHS" ]] || fatal "no architectures found in $BIN"
for arch in $ARCHS; do
  if ! xcrun nm -arch "$arch" "$BIN" >"$WORK/nm.txt"; then
    fail "nm failed on $BIN ($arch)"; continue
  fi
  rc=0; grep -qi "whisperkit" "$WORK/nm.txt" || rc=$?
  case $rc in
    0) fail "WhisperKit code linked into the app ($arch)" ;;
    1) pass "no WhisperKit code linked ($arch)" ;;
    *) fail "cannot read nm output for $BIN ($arch)" ;;
  esac
done

# Link inputs. Spike-only code (WhisperKit, the dev model downloader) is kept out by what the
# app links, not by symbol names: the generated project may depend on exactly these package
# products, and the Release link must not read any spike-only object.
PBXPROJ="${ZCLACK_PBXPROJ:-$ROOT/Zclack.xcodeproj/project.pbxproj}"
ALLOWED_PRODUCTS="ZclackCore ZclackAudio AppleSpeechEngine FluidAudioEngine AppleIntelligenceEngine"
if [[ ! -f "$PBXPROJ" ]]; then
  fail "$PBXPROJ not found; run xcodegen generate (or Tools/ci/build-app.sh)"
else
  # shellcheck disable=SC2086  # word-split the allowlist into arguments
  python3 -I - "$PBXPROJ" $ALLOWED_PRODUCTS <<'PY' || FAIL=1
import re, sys
text = open(sys.argv[1], encoding="utf-8").read()
allowed = set(sys.argv[2:])
found = set()
for body in re.findall(r"\{\s*isa = XCSwiftPackageProductDependency;([^}]*)\}", text):
    m = re.search(r'productName = "?([^";]+)"?;', body)
    if not m:
        print("FAIL  package product dependency without productName"); sys.exit(1)
    found.add(m.group(1).strip())
extra, missing = sorted(found - allowed), sorted(allowed - found)
for name in extra:
    print(f"FAIL  app depends on package product not in the allowlist: {name}")
for name in missing:
    print(f"FAIL  app does not depend on expected package product: {name}")
if not extra and not missing:
    print("PASS  app package products are exactly: " + ", ".join(sorted(found)))
sys.exit(1 if extra or missing else 0)
PY
fi

SPIKE_ONLY='WhisperKit|ArgmaxCore|WhisperKitEngine|FluidModelDownload'
LINK_LISTS=()
if [[ -n "${ZCLACK_LINKFILELIST:-}" ]]; then
  LINK_LISTS=("$ZCLACK_LINKFILELIST")
elif [[ -d "$ROOT/build/DerivedData.noindex/Build/Intermediates.noindex" ]]; then
  while IFS= read -r -d '' f; do LINK_LISTS+=("$f"); done < <(
    find "$ROOT/build/DerivedData.noindex/Build/Intermediates.noindex" -path '*/Release/*' -name Zclack.LinkFileList -print0)
fi
if [[ ${#LINK_LISTS[@]} -eq 0 ]]; then
  fail "no Release Zclack.LinkFileList under build/DerivedData.noindex; run Tools/ci/build-app.sh"
fi
for list in ${LINK_LISTS[@]+"${LINK_LISTS[@]}"}; do
  if [[ ! -f "$list" ]]; then fail "link file list not found: $list"; continue; fi
  if [[ ! -s "$list" ]]; then fail "link file list is empty: $list"; continue; fi
  rc=0; grep -Ei "$SPIKE_ONLY" "$list" >"$WORK/bad-inputs.txt" || rc=$?
  case $rc in
    0) fail "spike-only code in Release link inputs ($list): $(tr '\n' ' ' <"$WORK/bad-inputs.txt")" ;;
    1) pass "Release link inputs contain no spike-only code ($(basename "$(dirname "$list")"))" ;;
    *) fail "cannot read link file list: $list" ;;
  esac
done

# Apple Intelligence runs on this Mac only (ADR-010). Private Cloud Compute would send prompts
# off the Mac, so no source may name it and the executable must not reference it.
# The spike's evaluation code must use the on-device model only too.
# The override is space-separated; the defaults are an array, so a space in $ROOT is safe.
if [[ -n "${ZCLACK_CLOUD_SCAN_ROOTS:-}" ]]; then
  read -r -a CLOUD_SCAN_ROOTS <<<"$ZCLACK_CLOUD_SCAN_ROOTS"
else
  CLOUD_SCAN_ROOTS=("$ROOT/App/Sources" "$ROOT/Packages/ZclackCore/Sources"
                    "$ROOT/Packages/ZclackEngines/Sources" "$ROOT/Tools/spike/Sources")
fi
# grep exits 0 on a match, 1 on none, and >1 when a root is missing or unreadable: only 1 passes.
rc=0
grep -rIl "PrivateCloudCompute" "${CLOUD_SCAN_ROOTS[@]}" >"$WORK/cloud-src.txt" 2>"$WORK/cloud-src.err" || rc=$?
sed 's/^/      /' "$WORK/cloud-src.txt" "$WORK/cloud-src.err"
case $rc in
  0) fail "Private Cloud Compute referenced in sources" ;;
  1) pass "no source references Private Cloud Compute" ;;
  *) fail "cannot scan sources for Private Cloud Compute (grep exit $rc; roots: ${CLOUD_SCAN_ROOTS[*]})" ;;
esac
RES="$APP/Contents/Resources"
# Import manifest (ADR-016): the app checks imported models against Contents/Resources/models.sha256
# and models.json, which must be the published Tools/models files byte for byte, so the app can
# import only the models listed there.
IDENTITIES="${ZCLACK_MODELS_IDENTITIES:-$ROOT/Tools/models/models.json}"
IMPORT_OK=1
for pair in "models.sha256|$MODELS_MANIFEST" "models.json|$IDENTITIES"; do
  name="${pair%%|*}"; published="${pair#*|}"
  if [[ ! -f "$RES/$name" ]]; then
    fail "import manifest missing from the app: Contents/Resources/$name"; IMPORT_OK=0
  elif [[ ! -f "$published" ]]; then
    fail "published import manifest missing: $published"; IMPORT_OK=0
  elif ! cmp -s "$RES/$name" "$published"; then
    fail "import manifest in the app differs from ${published#"$ROOT"/}: Contents/Resources/$name"; IMPORT_OK=0
  fi
done
[[ $IMPORT_OK == 1 ]] && pass "import manifest in the app matches Tools/models (models.sha256, models.json)"

# Offline mode at launch: ZclackApp.init calls AppBootstrap.run(), which calls
# FluidOffline.enforce(). Each must be a real statement, not inside a comment. The app test
# launchEnforcedFluidOffline checks the same thing at run time.
APP_SOURCES="${ZCLACK_APP_SOURCES:-$ROOT/App/Sources}"
has_call() {  # has_call <file> <call>: the call is a statement on a non-comment line
  python3 -I - "$1" "$2" <<'PY'
import re, sys
try:
    text = open(sys.argv[1], encoding="utf-8").read()
except OSError as e:
    print(f"FAIL  cannot read {sys.argv[1]}: {e}"); sys.exit(2)
text = re.sub(r"/\*.*?\*/", "", text, flags=re.S)   # block comments
text = re.sub(r"//[^\n]*", "", text)                 # line comments
sys.exit(0 if re.search(r"^\s*" + re.escape(sys.argv[2]) + r"\s*;?\s*$", text, re.M) else 1)
PY
}
if has_call "$APP_SOURCES/ZclackApp.swift" "AppBootstrap.run()"; then pass "ZclackApp calls AppBootstrap.run() at launch"
else fail "App/Sources/ZclackApp.swift does not call AppBootstrap.run()"; fi
if has_call "$APP_SOURCES/AppBootstrap.swift" "FluidOffline.enforce()"; then pass "AppBootstrap calls FluidOffline.enforce()"
else fail "App/Sources/AppBootstrap.swift does not call FluidOffline.enforce()"; fi

# Clipboard stays on this Mac (PRIVACY.md): every pasteboard write goes through
# NSPasteboard.writeLocal (App/Sources/Dictation/LocalPasteboard.swift), which marks the
# contents current-host-only so Universal Clipboard never shares them.
python3 -I - "$APP_SOURCES" <<'PY' || FAIL=1
import os, re, sys
root = sys.argv[1]
helper = os.path.join(root, "Dictation", "LocalPasteboard.swift")
write = re.compile(r"\b(clearContents|declareTypes|addTypes|writeObjects|prepareForNewContents)\s*\(|"
                   r"(pasteboard|Pasteboard|\.general)\s*\.\s*set(String|Data|PropertyList)\s*\(")
def code(path):
    text = open(path, encoding="utf-8").read()
    text = re.sub(r"/\*.*?\*/", lambda m: "\n" * m.group(0).count("\n"), text, flags=re.S)
    return re.sub(r"//[^\n]*", "", text)
ok = True
try:
    if not re.search(r"prepareForNewContents\s*\(\s*with:\s*\.currentHostOnly\s*\)", code(helper)):
        print("FAIL  LocalPasteboard.swift: writeLocal no longer prepares current-host-only contents"); ok = False
except OSError as e:
    print(f"FAIL  pasteboard helper missing: {e}"); ok = False
for dirpath, _, files in os.walk(root):
    for name in sorted(files):
        path = os.path.join(dirpath, name)
        if not name.endswith(".swift") or os.path.abspath(path) == os.path.abspath(helper):
            continue
        for number, line in enumerate(code(path).splitlines(), 1):
            if write.search(line):
                print(f"FAIL  pasteboard write outside writeLocal: {os.path.relpath(path, root)}:{number}: {line.strip()}")
                ok = False
if ok:
    print("PASS  pasteboard writes stay on this Mac (only through writeLocal)")
sys.exit(0 if ok else 1)
PY

# The source checks below look at code only: swiftsrc.strip removes comments and string literals,
# so text inside them neither breaks a rule nor satisfies one.
cat >"$WORK/swiftsrc.py" <<'PY'
import re

STRING_START = re.compile(r'(#*)("""|")')
# A regex literal: #/…/#, or /…/ on one line where an operand can start (not a division).
EXTENDED_REGEX = re.compile(r"(#+)/(.*?)/\1", re.S)
BARE_REGEX = re.compile(r"(?<![^\s(\[{,:;=!&|?<>])/(?![\s/*])((?:\\.|[^/\\\n])*)(?<!\s)/")

def strip(text):
    """Swift source with comments and string literals blanked; newlines kept for line numbers.
    Regex literals lose only quotes, parentheses and comment marks, which would confuse the rest."""
    out, i, n = [], 0, len(text)
    while i < n:
        if text.startswith("//", i):
            j = text.find("\n", i)
            i = n if j < 0 else j
            continue
        if text.startswith("/*", i):  # Swift block comments nest
            depth = 0
            while i < n:
                if text.startswith("/*", i):
                    depth += 1; i += 2
                elif text.startswith("*/", i):
                    depth -= 1; i += 2
                    if depth == 0:
                        break
                else:
                    if text[i] == "\n":
                        out.append("\n")
                    i += 1
            continue
        m = EXTENDED_REGEX.match(text, i)
        body = m and m.group(2)
        if not m:
            m = BARE_REGEX.match(text, i)
            body = m and m.group(1)
        if m:
            out.append(re.sub(r'["()/]', " ", body))
            i = m.end()
            continue
        m = STRING_START.match(text, i)
        if m and (m.group(1) or text[i] == '"'):
            hashes, quote = m.group(1), m.group(2)
            close, raw = quote + hashes, bool(hashes)
            j = m.end()
            while j < n and not text.startswith(close, j):
                if quote == '"' and text[j] == "\n":  # never closed on its line: not a string after all
                    break
                if not raw and text[j] == "\\":
                    j += 1
                j += 1
            out.append('""' + "\n" * text.count("\n", i, j))
            i = min(n, j + len(close)) if text.startswith(close, j) else j
            continue
        out.append(text[i]); i += 1
    return "".join(out)
PY

# zclack hears its hotkey, not your typing (PRIVACY.md): nothing in the app's own source, or in
# the package sources linked into it (one per product above), uses an API that can watch keys or
# read other apps. Allowed, because none of them tells which key was typed elsewhere:
#   RegisterEventHotKey              tells zclack only about its own shortcut
#   CGEventSource.counterForEventType  how many keys and clicks, never which (ADR-019)
#   CGEventSource.flagsState         which modifier keys are down, before pasting
#   addLocalMonitorForEvents         only events sent to zclack, and only in the shortcut recorder
#   AXIsProcessTrusted, CGPreflightPostEventAccess, CGRequestPostEventAccess
#                                    ask about the permission to paste
# Tools/verify-app.sh looks for the same APIs in the built app, which also covers the libraries.
# The same rows keep every log line in one file, Diagnostics/ErrorLog.swift, which takes no text,
# so no dictated word can reach a log (PRIVACY.md, ADR-028).
PACKAGES="${ZCLACK_PACKAGES:-$ROOT/Packages}"
# shellcheck disable=SC2086  # word-split the allowlist into arguments
python3 -I - "$WORK" "$APP_SOURCES" "$PACKAGES" $ALLOWED_PRODUCTS <<'PY' || FAIL=1
import glob, os, re, sys
sys.path.insert(0, sys.argv[1])
from swiftsrc import strip
app, packages, products = sys.argv[2], sys.argv[3], sys.argv[4:]

# (what it is, pattern, files under App/Sources where it is allowed). Add a rule as a new row.
RULES = [
    ("key-watching API", r"\b(?:CGEventTapCreate\w*|tapCreate\w*|addGlobalMonitor\w*|IOHID\w*"
     r"|CG(?:Request|Preflight)ListenEventAccess|CGEventSource(?:Key|Button)State"
     r"|CGEventSource\s*\.\s*(?:keyState|buttonState)|GetKeys|GetEventMonitorTarget"
     r"|import\s+IOKit\.hid)\b", ()),
    ("API that reads other apps", r"\b(?:AXObserver\w*|AXUIElement\w*|CGWindowList\w*"
     r"|CGDisplayStream\w*|CGDisplayCreateImage\w*|ScreenCaptureKit|SCStream\w*|SCShareableContent"
     r"|SCScreenshotManager|ScriptingBridge|SBApplication|NSAppleScript|NSUserAppleScriptTask)\b", ()),
    ("local event monitor outside Settings/ShortcutRecorder.swift", r"\baddLocalMonitorForEvents\b",
     ("Settings/ShortcutRecorder.swift",)),
    ("logging outside Diagnostics/ErrorLog.swift",
     r"\b(?:Logger\s*(?:\.\s*init\s*)?\(|AppLogger\s*\(|os_log\b|os_signpost\b|OSLog(?:Store)?\b|OSSignposter\b"
     r"|NSLogv?\b|(?:debugPrint|print|dump)\s*\(|(?:fputs|fprintf|printf|v?syslog)\b"
     r"|FileHandle\s*\.\s*standard(?:Error|Output)\b)", ("Diagnostics/ErrorLog.swift",)),
]
roots = [(app, True)]
for product in products:
    found = glob.glob(os.path.join(glob.escape(packages), "*", "Sources", product))
    roots += [(path, False) for path in found] or [(os.path.join(packages, "*", "Sources", product), False)]
ok, files = True, 0
for root, is_app in roots:
    paths = sorted(os.path.join(d, n) for d, _, names in os.walk(root) for n in names if n.endswith(".swift"))
    if not paths:
        print(f"FAIL  key-watching check: no Swift sources under {root}"); ok = False
    for path in paths:
        rel = os.path.relpath(path, app if is_app else packages)
        try:
            text = strip(open(path, encoding="utf-8").read())
        except (OSError, UnicodeDecodeError) as e:
            print(f"FAIL  key-watching check cannot read {rel}: {e}"); ok = False
            continue
        files += 1
        for what, pattern, allowed in RULES:
            if is_app and rel in allowed:
                continue
            for m in re.finditer(pattern, text):
                number = text.count("\n", 0, m.start()) + 1
                print(f"FAIL  {what}: {rel}:{number}: {' '.join(m.group(0).split())}"); ok = False
if ok:
    print(f"PASS  no source watches keys or reads other apps, and only ErrorLog logs ({files} files)")
sys.exit(0 if ok else 1)
PY

# Saved history never syncs (PRIVACY.md, ADR-015). In App/Sources, with comments and string
# literals removed first (so text inside them proves nothing):
# - every ModelConfiguration(...) / ModelConfiguration.init(...) / `: ModelConfiguration = .init(...)`
#   passes cloudKitDatabase: .none;
# - every ModelContainer(...), also one written as .init(for:), passes configurations: (the convenience initializers without it use
#   a default configuration, which syncs when CloudKit is available), and any `.init(` inside its
#   arguments passes cloudKitDatabase: .none too;
# - no SwiftUI `.modelContainer(` modifier (it builds a default configuration);
# - no CloudKit import (any attributes or import kind) and no CloudKit sync classes;
# - if any source imports SwiftData, at least one ModelConfiguration exists.
# Fails closed: an unreadable file, a missing root or no Swift files at all is a failure.
python3 -I - "$WORK" "$APP_SOURCES" <<'PY' || FAIL=1
import os, re, sys
sys.path.insert(0, sys.argv[1])
from swiftsrc import strip
root = sys.argv[2]
def args(text, start):
    """The text between the "(" just before `start` and its matching ")"."""
    depth, i = 1, start
    while i < len(text) and depth:
        depth += {"(": 1, ")": -1}.get(text[i], 0)
        i += 1
    return text[start:i - 1] if depth == 0 else text[start:]

NONE = re.compile(r"\bcloudKitDatabase\s*:\s*\.none\b")
CONFIG = re.compile(r"\bModelConfiguration\s*(?:\.init)?\s*\(|:\s*ModelConfiguration\s*[?!]?\s*=\s*\.init\s*\(")
# ".init(for:" is a container whose type is written elsewhere ("let c: ModelContainer = try .init(for:").
CONTAINER = re.compile(r"\bModelContainer\s*(?:\.init)?\s*\(|(?<![\w.])\.init\s*\((?=\s*for\s*:)")
INFERRED_INIT = re.compile(r"(?<![\w.])\.init\s*\(")
CLOUDKIT_IMPORT = re.compile(r"^\s*(@\w+(\([^)]*\))?\s+)*import\s+(\w+\s+)?CloudKit\b", re.M)
SWIFTDATA_IMPORT = re.compile(r"^\s*(@\w+(\([^)]*\))?\s+)*import\s+(\w+\s+)?SwiftData\b", re.M)
CLOUDKIT_API = re.compile(r"\b(NSPersistentCloudKitContainer\w*|CKContainer|CKDatabase)\b")
MODIFIER = re.compile(r"\.modelContainer\s*\(")

ok, configs, files, swiftdata = True, 0, 0, False
def fail(message):
    global ok
    print(f"FAIL  {message}"); ok = False
def line_of(text, pos):
    return text.count("\n", 0, pos) + 1

if not os.path.isdir(root):
    fail(f"CloudKit check: source directory not found: {root}")
for dirpath, _, names in os.walk(root):
    for name in sorted(names):
        if not name.endswith(".swift"):
            continue
        path = os.path.join(dirpath, name)
        rel = os.path.relpath(path, root)
        try:
            text = strip(open(path, encoding="utf-8").read())
        except (OSError, UnicodeDecodeError) as e:
            fail(f"CloudKit check cannot read {rel}: {e}"); continue
        files += 1
        if CLOUDKIT_IMPORT.search(text):
            fail(f"CloudKit imported: {rel}")
        if SWIFTDATA_IMPORT.search(text):
            swiftdata = True
        for m in CLOUDKIT_API.finditer(text):
            fail(f"CloudKit API used: {rel}:{line_of(text, m.start())}: {m.group(1)}")
        for m in MODIFIER.finditer(text):
            fail(f"modelContainer modifier (default, syncable configuration): {rel}:{line_of(text, m.start())}")
        for m in CONFIG.finditer(text):
            configs += 1
            if not NONE.search(args(text, m.end())):
                fail(f"ModelConfiguration without cloudKitDatabase: .none: {rel}:{line_of(text, m.start())}")
        for m in CONTAINER.finditer(text):
            body = args(text, m.end())
            if not re.search(r"\bconfigurations\s*:", body):
                fail(f"ModelContainer without configurations: {rel}:{line_of(text, m.start())}")
            for inner in INFERRED_INIT.finditer(body):
                if not NONE.search(args(body, inner.end())):
                    fail(f"ModelContainer configuration without cloudKitDatabase: .none: {rel}:{line_of(text, m.start())}")
if files == 0:
    fail(f"CloudKit check: no Swift sources under {root}")
if swiftdata and configs == 0:
    fail("a source imports SwiftData but no ModelConfiguration (with cloudKitDatabase: .none) exists")
if ok:
    print(f"PASS  local stores never sync (CloudKit off in {configs} ModelConfiguration, "
          f"no default containers, no CloudKit import or classes; {files} files)")
sys.exit(0 if ok else 1)
PY

exit $FAIL
