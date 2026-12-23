#!/usr/bin/env bash
# Verifies zclack's privacy guarantees on a built app (see PRIVACY.md, ADR-008).
# Usage: check-privacy.sh [path/to/Zclack.app]   (builds Release if no path is given)
# The link-input checks read the generated Zclack.xcodeproj and the Release build in
# build/DerivedData.noindex, so a source build (Tools/ci/build-app.sh) must exist even when a path
# is given. Test overrides: ZCLACK_PBXPROJ (project.pbxproj), ZCLACK_LINKFILELIST (one
# Zclack.LinkFileList), ZCLACK_APP_SOURCES (directory holding the App/Sources files), ZCLACK_MODELS_MANIFEST (models.sha256),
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

# The executable is whatever Info.plist names, not an assumed file name.
[[ -d "$APP" ]] || fatal "app bundle not found: $APP"
INFO="$APP/Contents/Info.plist"
[[ -f "$INFO" ]] || fatal "Info.plist missing: $INFO"
EXE_NAME="$(/usr/libexec/PlistBuddy -c "Print :CFBundleExecutable" "$INFO")" \
  || fatal "cannot read CFBundleExecutable from $INFO"
[[ -n "$EXE_NAME" && "$EXE_NAME" != */* ]] || fatal "invalid CFBundleExecutable: '$EXE_NAME'"
BIN="$APP/Contents/MacOS/$EXE_NAME"
[[ -f "$BIN" ]] || fatal "executable missing: $BIN (CFBundleExecutable=$EXE_NAME)"
ARCHS="$(xcrun lipo -archs "$BIN")" || fatal "cannot read architectures of $BIN"
[[ -n "$ARCHS" ]] || fatal "no architectures found in $BIN"

# The signature must be intact, so what is inspected below is what macOS enforces.
if codesign --verify --strict "$APP" 2>"$WORK/verify.err"; then pass "code signature valid"
else cat "$WORK/verify.err"; fail "code signature invalid"; fi

# Entitlements are an allowlist: exactly these keys, each true. Any other key fails,
# including network.client/server, temporary exceptions, get-task-allow, read-write file access
# and security-scoped bookmarks. user-selected.read-only lets zclack read the one folder the user
# picks in Settings › Dictation › Advanced › Import Model… (ADR-016); it grants no network or write access.
ALLOWED_ENTITLEMENTS="com.apple.security.app-sandbox com.apple.security.device.audio-input com.apple.security.files.user-selected.read-only"
for arch in $ARCHS; do
  ENT="$WORK/entitlements-$arch.plist"
  if ! codesign -d --arch "$arch" --entitlements - --xml "$APP" >"$ENT" 2>"$WORK/codesign.err"; then
    cat "$WORK/codesign.err"; fail "cannot read entitlements of $APP ($arch)"; continue
  fi
  # shellcheck disable=SC2086  # word-split the allowlist into arguments
  python3 -I - "$ENT" "$arch" $ALLOWED_ENTITLEMENTS <<'PY' || FAIL=1
import plistlib, sys
path, arch, allowed = sys.argv[1], sys.argv[2], sys.argv[3:]
data = open(path, "rb").read()
if not data.strip():
    print(f"FAIL  no entitlements found ({arch})"); sys.exit(1)
try:
    ents = plistlib.loads(data)
except Exception as e:
    print(f"FAIL  cannot parse entitlements ({arch}): {e}"); sys.exit(1)
if not isinstance(ents, dict):
    print(f"FAIL  entitlements are not a dictionary ({arch})"); sys.exit(1)
ok = True
for key in allowed:
    if ents.get(key) is True:
        print(f"PASS  {key} = true ({arch})")
    else:
        print(f"FAIL  {key} must be true, found {ents.get(key)!r} ({arch})"); ok = False
extra = sorted(set(ents) - set(allowed))
for key in extra:
    print(f"FAIL  entitlement not allowed: {key} = {ents[key]!r} ({arch})"); ok = False
if not extra:
    print(f"PASS  no other entitlements ({arch})")
sys.exit(0 if ok else 1)
PY

  # Hardened runtime: the CodeDirectory flags must include "runtime".
  if ! codesign -dv --arch "$arch" "$APP" >"$WORK/cd.txt" 2>&1; then
    cat "$WORK/cd.txt"; fail "cannot read code directory of $APP ($arch)"; continue
  fi
  FLAGS="$(sed -nE 's/^CodeDirectory .*flags=[^(]*\(([^)]*)\).*/\1/p' "$WORK/cd.txt")"
  if [[ ",$FLAGS," == *",runtime,"* ]]; then pass "hardened runtime enabled ($arch)"
  else fail "hardened runtime not enabled ($arch; flags: ${FLAGS:-none})"; fi
done

# Nested code: the main executable must be the only Mach-O or executable file in the
# bundle, and no Frameworks, PlugIns, XPCServices, Helpers or LoginItems may exist.
python3 -I - "$APP" "$BIN" <<'PY' || FAIL=1
import os, stat, sys
app, main = os.path.realpath(sys.argv[1]), os.path.realpath(sys.argv[2])
MAGICS = {bytes.fromhex(m) for m in
          ("feedface", "cefaedfe", "feedfacf", "cffaedfe", "cafebabe", "bebafeca", "cafebabf", "bfbafeca")}
found = []
for sub in ("Frameworks", "SharedFrameworks", "PlugIns", "XPCServices", "Helpers", "Extensions",
            "Library/LoginItems", "Library/LaunchServices", "Library/SystemExtensions"):
    if os.path.lexists(os.path.join(app, "Contents", sub)):
        found.append(f"Contents/{sub} exists")
for dirpath, dirnames, filenames in os.walk(app):
    for name in filenames + [d for d in dirnames if os.path.islink(os.path.join(dirpath, d))]:
        path = os.path.join(dirpath, name)
        rel = os.path.relpath(path, app)
        if os.path.islink(path):
            found.append(f"symlink {rel} -> {os.readlink(path)}")
            continue
        if os.path.realpath(path) == main:
            continue
        with open(path, "rb") as f:
            magic = f.read(4)
        if magic in MAGICS:
            found.append(f"Mach-O {rel}")
        elif os.stat(path).st_mode & (stat.S_IXUSR | stat.S_IXGRP | stat.S_IXOTH):
            found.append(f"executable file {rel}")
for item in found:
    print(f"FAIL  nested code: {item}")
if not found:
    print(f"PASS  no nested code (only {os.path.relpath(main, app)})")
sys.exit(1 if found else 0)
PY

# Binary checks run on every architecture slice of the executable.
for arch in $ARCHS; do
  if ! xcrun otool -arch "$arch" -L "$BIN" >"$WORK/otool.txt"; then
    fail "otool failed on $BIN ($arch)"; continue
  fi
  # Header lines ("<path>:" or "<path> (architecture x):") end in ':'; dependency lines do not.
  BAD_LIBS="$(awk '!/:$/ && $1 !~ /^(\/System\/Library\/|\/usr\/lib\/)/ {print $1}' "$WORK/otool.txt")"
  [[ -z "$BAD_LIBS" ]] && pass "links only system libraries ($arch)" || fail "non-system libraries linked ($arch): $BAD_LIBS"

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
# nm's output goes to a file, never into `grep -q` through a pipe: under pipefail, grep -q exits
# at the first match, nm dies of SIGPIPE writing the rest, and the pipeline reads as "no match".
CLOUD_FAIL=0
for arch in $ARCHS; do
  if ! xcrun nm -arch "$arch" -u "$BIN" >"$WORK/nm-undefined-$arch.txt"; then
    fail "nm -u failed on $BIN ($arch)"; CLOUD_FAIL=1; continue
  fi
  rc=0; grep -q "PrivateCloudCompute" "$WORK/nm-undefined-$arch.txt" || rc=$?
  case $rc in
    0) fail "executable references Private Cloud Compute ($arch)"; CLOUD_FAIL=1 ;;
    1) ;;
    *) fail "cannot read nm -u output for $BIN ($arch)"; CLOUD_FAIL=1 ;;
  esac
done
# String references too (type names, selectors, dlsym names), in every slice.
rc=0; grep -aq "PrivateCloudCompute" "$BIN" || rc=$?
case $rc in
  0) fail "executable contains the string PrivateCloudCompute"; CLOUD_FAIL=1 ;;
  1) ;;
  *) fail "cannot read $BIN to scan for Private Cloud Compute"; CLOUD_FAIL=1 ;;
esac
[[ $CLOUD_FAIL == 0 ]] && pass "executable does not reference Private Cloud Compute"

# Bundled models: exactly the files in Tools/models/models.sha256, each with its recorded hash
# (spec §3.6). Model files are data; the nested-code check above already rejects executables.
MODELS_MANIFEST="${ZCLACK_MODELS_MANIFEST:-$ROOT/Tools/models/models.sha256}"
RES="$APP/Contents/Resources"
MANIFEST_SHOWN="${MODELS_MANIFEST#"$ROOT"/}"
if [[ ! -s "$MODELS_MANIFEST" ]]; then
  fail "model manifest missing or empty: $MODELS_MANIFEST"
elif [[ ! -d "$RES/Models" ]]; then
  fail "bundled models missing: Contents/Resources/Models"
else
  expected="$(awk '{print $2}' "$MODELS_MANIFEST" | LC_ALL=C sort)"
  actual="$(cd "$RES" && find Models -type f | LC_ALL=C sort)"
  if [[ "$expected" != "$actual" ]]; then
    diff <(echo "$expected") <(echo "$actual") | sed 's/^/      /' || true
    fail "bundled model files differ from the manifest"
  elif (cd "$RES" && shasum -a 256 -c --quiet "$MODELS_MANIFEST") >"$WORK/models.err" 2>&1; then
    pass "bundled models match ${MANIFEST_SHOWN} ($(echo "$expected" | wc -l | tr -d ' ') files)"
  else
    sed 's/^/      /' "$WORK/models.err"
    fail "bundled model hash mismatch"
  fi
fi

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
python3 -I - "$APP_SOURCES" <<'PY' || FAIL=1
import os, re, sys
root = sys.argv[1]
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
