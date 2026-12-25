#!/bin/bash
# Checks what a built Zclack.app can show about zclack's privacy promises (PRIVACY.md).
# Usage: verify-app.sh [path/to/Zclack.app [models.sha256]]   (default: /Applications/Zclack.app)
# It works when downloaded on its own, on a Mac without Xcode or its command line tools: it uses
# only what macOS itself has (codesign, plutil, PlistBuddy, shasum, perl). It only reads, and it
# never goes online. It exits 0 only if every check passes, 1 if one fails, and 2 if the app
# could not be inspected. ZCLACK_VERIFY_PART=1 leaves out the closing notes, for check-privacy.sh,
# which runs this as its checks of the app itself.
set -euo pipefail
# Apple's own tools only, whatever else is installed.
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
unset PERL5LIB PERL5OPT
export LC_ALL=C

APP="${1:-/Applications/Zclack.app}"
PUBLISHED="${2-}"
FAIL=0
pass() { echo "PASS  $1"; }
fail() { echo "FAIL  $1"; FAIL=1; }
fatal() { echo "FAIL  $1"; exit 2; }

WORK="$(mktemp -d)"; trap 'rm -rf "$WORK"' EXIT

# The executable is whatever Info.plist names, not an assumed file name.
[[ -d "$APP" ]] || fatal "app bundle not found: $APP"
APP="$(cd "$APP" && pwd -P)"
INFO="$APP/Contents/Info.plist"
[[ -f "$INFO" ]] || fatal "Info.plist missing: $INFO"
EXE_NAME="$(/usr/libexec/PlistBuddy -c "Print :CFBundleExecutable" "$INFO")" \
  || fatal "cannot read CFBundleExecutable from $INFO"
[[ -n "$EXE_NAME" && "$EXE_NAME" != */* ]] || fatal "invalid CFBundleExecutable: '$EXE_NAME'"
BIN="$APP/Contents/MacOS/$EXE_NAME"
[[ -f "$BIN" ]] || fatal "executable missing: $BIN (CFBundleExecutable=$EXE_NAME)"
echo "Checking $APP"

# The executable, read directly: otool, nm and lipo need developer tools. For every architecture
# this reads the Mach-O load commands (which libraries are loaded), the symbol table (which
# functions are imported) and the bytes (names looked up while the app runs).
#
# Keys and other apps: what may not appear, because it can watch keys or read other apps.
#   Event taps, global event monitors (also Carbon's), IOHID, the Input Monitoring permission,
#   key and button state, Accessibility elements and observers, screen and window capture, and
#   scripting other apps.
# What is allowed, because it never tells which key was typed elsewhere:
#   RegisterEventHotKey               tells zclack only about its own shortcut
#   CGEventSourceCounterForEventType  how many keys and clicks, never which (ADR-019)
#   CGEventSourceFlagsState           which modifier keys are down, before pasting
#   addLocalMonitorForEvents          only events sent to zclack itself (the shortcut recorder)
#   AXIsProcessTrusted, CGPreflightPostEventAccess, CGRequestPostEventAccess
#                                     ask about the permission to paste
cat >"$WORK/macho.pl" <<'PERL'
use strict; use warnings;
my $path = shift;
open(my $fh, '<:raw', $path) or die "cannot open: $!\n";
my $data = do { local $/; <$fh> };
sub bytes_at {
    my ($buf, $off, $len) = @_;
    die "truncated Mach-O\n" if $off + $len > length($buf);
    return substr($buf, $off, $len);
}
my @slices;
my $magic = unpack('N', bytes_at($data, 0, 4));
if ($magic == 0xcafebabe || $magic == 0xcafebabf) {
    my $wide = $magic == 0xcafebabf;
    for my $i (0 .. unpack('N', bytes_at($data, 4, 4)) - 1) {
        my ($cpu, $sub, $offset, $size) = $wide
            ? (unpack('N N Q> Q>', bytes_at($data, 8 + 32 * $i, 32)))
            : (unpack('N N N N', bytes_at($data, 8 + 20 * $i, 20)));
        push @slices, [bytes_at($data, $offset, $size), $cpu, $sub];
    }
} else {
    @slices = ([$data]);
}
die "no architectures\n" unless @slices;

my $api = qr/CGEventTap\w+|IOHID\w+|CG(?:Request|Preflight)ListenEventAccess
    |CGEventSource(?:Key|Button)State|GetKeys|GetEventMonitorTarget|AX(?:Observer|UIElement)\w+
    |CGWindowList\w+|CGDisplayStream\w+|CGDisplayCreateImage\w*
    |OBJC_CLASS_\$_(?:SCStream|SCShareableContent|SCScreenshotManager|NSAppleScript|NSUserAppleScriptTask|SBApplication)/x;
my %dylib = map { $_ => 1 } (0xc, 0x20, 0x80000018, 0x8000001f, 0x80000023);

my %taken;
for (@slices) {
    my ($slice, $listed_cpu, $listed_sub) = @$_;
    my $m = unpack('V', bytes_at($slice, 0, 4));
    die sprintf("not a 64-bit Mach-O (magic %08x)\n", $m) unless $m == 0xfeedfacf;
    my (undef, $cpu, $sub, undef, $ncmds) = unpack('V5', bytes_at($slice, 0, 20));
    die "the list of architectures disagrees with a slice\n"
        if defined $listed_cpu && ($listed_cpu != $cpu || $listed_sub != $sub);
    # One name for each slice: codesign --arch arm64 reads only one of several arm64 slices,
    # so codesign is asked for each by its two numbers.
    my $kind = $sub & 0xffffff;
    my $arch = $cpu == 0x01000007 ? ($kind == 3 ? 'x86_64' : $kind == 8 ? 'x86_64h' : "x86_64/$kind")
             : $cpu == 0x0100000c ? ($kind == 0 ? 'arm64' : $kind == 2 ? 'arm64e' : "arm64/$kind")
             : die "unknown processor type $cpu\n";
    die "two slices that cannot be told apart ($arch)\n" if $taken{$arch}++;
    print "arch $arch $cpu,$sub\n";
    my ($at, $libs, @imports, @strings) = (32, 0);
    my ($nsymbols, $first, $count, %named) = (0);
    for (1 .. $ncmds) {
        my ($cmd, $size) = unpack('V2', bytes_at($slice, $at, 8));
        die "bad load command\n" if $size < 8;
        my $body = bytes_at($slice, $at, $size);
        if ($dylib{$cmd} || $cmd == 0xe) {   # a library, or the dynamic loader
            my $name = unpack('Z*', substr($body, unpack('x8 V', $body)));
            $libs++ if $dylib{$cmd};
            print "badlib $arch $name\n"
                unless $name =~ m{^(?:/System/Library/|/usr/lib/)} && $name !~ m{/\.\./};
            print "keys $arch $name\n" if $name =~ m{/(?:ScreenCaptureKit|ScriptingBridge)\.framework/};
        } elsif ($cmd == 0x27) {             # LC_DYLD_ENVIRONMENT redirects library loading
            print "badlib $arch (a DYLD environment setting)\n";
        } elsif ($cmd == 0x19) {             # LC_SEGMENT_64: collect the C string sections
            for my $i (0 .. unpack('x64 V', $body) - 1) {
                my ($length, $offset, $flags) = unpack('x40 Q< V x12 V', bytes_at($body, 72 + 80 * $i, 80));
                push @strings, split(/\0/, bytes_at($slice, $offset, $length)) if ($flags & 0xff) == 2;
            }
        } elsif ($cmd == 0xb) {              # LC_DYSYMTAB: where the imported symbols are
            ($first, $count) = unpack('x24 V2', $body);
        } elsif ($cmd == 0x2) {              # LC_SYMTAB
            $nsymbols = unpack('x12 V', $body);
            my ($symoff, $nsyms, $stroff, $strsize) = unpack('x8 V4', $body);
            my $strings = bytes_at($slice, $stroff, $strsize);
            for my $i (0 .. $nsyms - 1) {
                my ($strx, $type) = unpack('V C', bytes_at($slice, $symoff + 16 * $i, 16));
                die "bad symbol name\n" if $strx && $strx >= $strsize;
                my $name = $strx ? unpack('Z*', substr($strings, $strx)) : '';
                my $imported = !($type & 0xe0) && !($type & 0x0e) && ($type & 1);
                $named{$i} = 1 if $imported && $name ne '';
                push @imports, $name if $imported;   # imported symbols only
            }
        }
        $at += $size;
    }
    die "no libraries found ($arch)\n" unless $libs;
    # An app's symbol table lists what it imports, where the load commands say. An emptied one
    # hides that, though the app still runs.
    print "badsymbols $arch\n"
        unless $nsymbols && defined $first && $first + $count <= $nsymbols
            && !grep { !$named{$_} } $first .. $first + $count - 1;

    my %seen;
    print "cloudimport $arch\n" if grep { /PrivateCloudCompute/ } @imports;
    print "cloudstring $arch\n" if index($slice, 'PrivateCloudCompute') >= 0;
    for (@imports) {
        next unless /^_($api)$/;
        $seen{$1} = 1;
        print "keys $arch imports $_\n";
    }
    # A whole C string: what dlsym or NSSelectorFromString would be given.
    # The second scan finds names outside the string sections, such as in the import tables. There
    # a name follows a NUL or starts with "_": in bind opcodes a flag byte comes before it.
    for ((map { /^_?($api)$/ ? $1 : () } @strings), $slice =~ /(?:(?<=\0)|_)($api)(?=\0)/g) {
        /^($api)$/ or next;
        print "keys $arch names $1 in a string\n" unless $seen{$1}++;
    }
    print "keys $arch has the selector of the global event monitor\n"
        if index($slice, 'addGlobalMonitorForEventsMatchingMask:') >= 0;
}
PERL
perl "$WORK/macho.pl" "$BIN" >"$WORK/macho.txt" 2>"$WORK/macho.err" \
  || fatal "cannot read the executable $BIN: $(cat "$WORK/macho.err")"
ARCHS="$(awk '$1 == "arch" {print $2}' "$WORK/macho.txt")"
# slice <name>: that slice's processor type and subtype, which is how codesign is asked for it.
slice() { awk -v a="$1" '$1 == "arch" && $2 == a { print $3 }' "$WORK/macho.txt"; }
[[ -n "$ARCHS" ]] || fatal "no architectures found in $BIN"

# The signature must be intact, so what is inspected below is what macOS enforces.
if codesign --verify --strict "$APP" 2>"$WORK/verify.err"; then
  pass "code signature valid: the app has not changed since it was signed"
else
  cat "$WORK/verify.err"; fail "code signature invalid: the app was changed after it was signed"
fi

# Entitlements are an allowlist: exactly these keys, each true. Any other key fails,
# including network.client/server, temporary exceptions, get-task-allow, read-write file access
# and security-scoped bookmarks. user-selected.read-only lets zclack read the one folder the user
# picks in Settings › Dictation › Advanced › Import Model… (ADR-016); it grants no network or write access.
cat >"$WORK/entitlements.pl" <<'PERL'
use strict; use warnings; use JSON::PP;
my ($path, $arch) = @ARGV;
my %meaning = (
    'com.apple.security.app-sandbox' => 'macOS keeps the app in its sandbox, so it has no network access',
    'com.apple.security.device.audio-input' => 'it may use the microphone',
    'com.apple.security.files.user-selected.read-only' => 'it may read, not change, a folder you choose',
);
open(my $fh, '<:raw', $path) or die "cannot open\n";
my $ents = eval { JSON::PP->new->utf8->decode(do { local $/; <$fh> }) };
if (ref($ents) ne 'HASH') { print "FAIL  cannot parse entitlements ($arch)\n"; exit 1 }
my $ok = 1;
for my $key (sort keys %meaning) {
    my $v = $ents->{$key};
    if (ref($v) eq 'JSON::PP::Boolean' && $v) { print "PASS  $key = true ($arch): $meaning{$key}\n" }
    else { print "FAIL  $key must be true, found ", JSON::PP->new->allow_nonref->encode($v), " ($arch)\n"; $ok = 0 }
}
my @extra = grep { !exists $meaning{$_} } sort keys %$ents;
for my $key (@extra) {
    print "FAIL  entitlement not allowed: $key = ", JSON::PP->new->allow_nonref->canonical->encode($ents->{$key}), " ($arch)\n";
    $ok = 0;
}
print "PASS  no other entitlements ($arch): no network access and no other rights\n" unless @extra;
exit($ok ? 0 : 1);
PERL
for arch in $ARCHS; do
  ENT="$WORK/entitlements-${arch//\//-}"
  if ! codesign --verify --strict --arch "$(slice "$arch")" "$APP" 2>"$WORK/verify.err"; then
    cat "$WORK/verify.err"; fail "code signature invalid ($arch)"
  fi
  if ! codesign -d --arch "$(slice "$arch")" --entitlements - --xml "$APP" >"$ENT.plist" 2>"$WORK/codesign.err"; then
    cat "$WORK/codesign.err"; fail "cannot read entitlements of $APP ($arch)"
  elif [[ ! -s "$ENT.plist" ]]; then
    fail "no entitlements found ($arch)"
  elif ! plutil -convert json -o "$ENT.json" "$ENT.plist" >/dev/null 2>&1; then
    fail "cannot parse entitlements ($arch)"
  else
    perl "$WORK/entitlements.pl" "$ENT.json" "$arch" || FAIL=1
  fi

  # Hardened runtime: the CodeDirectory flags must include "runtime".
  if ! codesign -dv --arch "$(slice "$arch")" "$APP" >"$WORK/cd.txt" 2>&1; then
    cat "$WORK/cd.txt"; fail "cannot read code directory of $APP ($arch)"; continue
  fi
  FLAGS="$(sed -nE 's/^CodeDirectory .*flags=[^(]*\(([^)]*)\).*/\1/p' "$WORK/cd.txt")"
  if [[ ",$FLAGS," == *",runtime,"* ]]; then
    pass "hardened runtime enabled ($arch): macOS refuses injected code"
  else
    fail "hardened runtime not enabled ($arch; flags: ${FLAGS:-none})"
  fi
done

# Nested code: the main executable must be the only Mach-O or executable file in the
# bundle, and no Frameworks, PlugIns, XPCServices, Helpers or LoginItems may exist.
cat >"$WORK/nested.pl" <<'PERL'
use strict; use warnings; use File::Find;
my ($app, $main) = @ARGV;
my %magic = map { $_ => 1 } qw(feedface cefaedfe feedfacf cffaedfe cafebabe bebafeca cafebabf bfbafeca);
my @found;
for (qw(Frameworks SharedFrameworks PlugIns XPCServices Helpers Extensions
        Library/LoginItems Library/LaunchServices Library/SystemExtensions)) {
    push @found, "Contents/$_ exists" if -l "$app/Contents/$_" || -e "$app/Contents/$_";
}
find({ no_chdir => 1, wanted => sub {
    my $path = $File::Find::name;
    return if $path eq $app;
    my $rel = substr($path, length($app) + 1);
    if (-l $path) { push @found, "symlink $rel -> " . readlink($path); return }
    return if -d $path || $path eq $main;
    open(my $fh, '<:raw', $path) or do { push @found, "unreadable file $rel"; return };
    my $head = '';
    read($fh, $head, 4);
    if ($magic{unpack('H*', $head)}) { push @found, "Mach-O $rel" }
    elsif ((stat $path)[2] & 0111) { push @found, "executable file $rel" }
} }, $app);
print "FAIL  nested code: $_\n" for @found;
print "PASS  no nested code (only ", substr($main, length($app) + 1), "): nothing else in the app can run\n" unless @found;
exit(@found ? 1 : 0);
PERL
perl "$WORK/nested.pl" "$APP" "$BIN" || FAIL=1

# What the executable loads and names, per architecture.
CLOUD_FAIL=0
for arch in $ARCHS; do
  bad="$(awk -v a="$arch" '$1 == "badlib" && $2 == a { sub(/^[^ ]+ [^ ]+ /, ""); printf "%s ", $0 }' "$WORK/macho.txt")"
  if [[ -z "$bad" ]]; then pass "links only system libraries ($arch): all the other code it loads is part of macOS"
  else fail "non-system libraries linked ($arch): $bad"; fi
  if grep -qx "badsymbols $arch" "$WORK/macho.txt"; then
    fail "symbol table empty or not as the load commands say ($arch): what the app imports is hidden"
  fi
  if grep -qx "cloudimport $arch" "$WORK/macho.txt"; then
    fail "executable references Private Cloud Compute ($arch)"; CLOUD_FAIL=1
  fi
  if grep -qx "cloudstring $arch" "$WORK/macho.txt"; then
    fail "executable contains the string PrivateCloudCompute ($arch)"; CLOUD_FAIL=1
  fi
  keys="$(awk -v a="$arch" '$1 == "keys" && $2 == a { sub(/^[^ ]+ [^ ]+ /, ""); print }' "$WORK/macho.txt")"
  if [[ -z "$keys" ]]; then
    pass "no key-watching APIs ($arch): none of the known ways to watch your typing or read other apps"
  else
    while IFS= read -r line; do fail "key-watching API ($arch): executable $line"; done <<<"$keys"
  fi
done
[[ $CLOUD_FAIL == 0 ]] && pass "executable does not reference Private Cloud Compute: AI cleanup cannot send text to Apple's servers"

# Bundled models: exactly the files in a fingerprint list, each with its recorded hash.
# check_models <list> <name to show>
RES="$APP/Contents/Resources"
MODELS_OK=0
check_models() {
  local list="$1" shown="$2" expected actual
  if [[ ! -s "$list" ]]; then fail "model manifest missing or empty: $shown"; return; fi
  if [[ ! -d "$RES/Models" ]]; then fail "bundled models missing: Contents/Resources/Models"; return; fi
  list="$(cd "$(dirname "$list")" && pwd)/$(basename "$list")"
  expected="$(awk '{print $2}' "$list" | sort)"
  actual="$(cd "$RES" && find Models -type f | sort)"
  if [[ "$expected" != "$actual" ]]; then
    diff <(echo "$expected") <(echo "$actual") | sed 's/^/      /' || true
    fail "bundled model files differ from the manifest $shown"
  elif (cd "$RES" && shasum -a 256 -c --quiet "$list") >"$WORK/models.err" 2>&1; then
    pass "bundled models match $shown ($(echo "$expected" | wc -l | tr -d ' ') files): the speech models are the listed ones"
    MODELS_OK=1
  else
    sed 's/^/      /' "$WORK/models.err"
    fail "bundled model hash mismatch against $shown"
  fi
}
check_models "$RES/models.sha256" "the fingerprints inside the app"
if [[ $# -ge 2 ]]; then
  # The same list needs no second reading of the models: what was said above holds for it too.
  if [[ $MODELS_OK == 1 && -s "$PUBLISHED" ]] && cmp -s "$PUBLISHED" "$RES/models.sha256"; then
    pass "bundled models match $PUBLISHED: it is the same list as the one inside the app"
  else
    check_models "$PUBLISHED" "$PUBLISHED"
  fi
fi

if [[ "${ZCLACK_VERIFY_PART:-}" != 1 ]]; then
  signer="$(codesign -dvv "$APP" 2>&1 | sed -n 's/^Authority=//p' | head -1 || true)"
  echo
  if [[ $FAIL == 0 ]]; then echo "All checks passed."; else echo "At least one check failed. See the FAIL lines."; fi
  cat <<NOTES

What this cannot show
  - Who built the app. It is signed by: ${signer:-no certificate (ad-hoc signature)}.
    A valid signature only means that nothing changed since signing.
  - What the source code does, or that this app was built from the published source. A name can
    also be put together while the app runs, or use an API that is not on this script's list.
  - That the fingerprints inside the app are the published ones, unless you gave the published
    Tools/models/models.sha256 as the second argument.

How to check that
  - Read the source code, build it yourself, and run Tools/ci/check-privacy.sh from your copy.
  - Watch the app with a network monitor. It opens no connections.
NOTES
fi
exit $FAIL
