#!/usr/bin/env bash
# Every remote Swift package the project resolves must have a row in THIRD_PARTY_LICENSES.md
# whose Source URL names exactly the same repository and whose Version column names the resolved
# version. An update therefore needs its license looked at again before the check passes.
#
# Inputs:
#   - every committed Package.resolved under Packages/ and Tools/ (v1, v2 and v3 formats)
#   - the app's own resolution, build/DerivedData.noindex/SourcePackages/workspace-state.json,
#     written by Tools/ci/build-app.sh
# URLs are compared exactly after normalizing (lowercase, no trailing "/" or ".git",
# scp-style "git@host:owner/name" read as "host/owner/name").
#
# Not visible to this check, and covered manually in the register: binary targets fetched by
# URL (for example xcframework zips) and sources vendored inside another package.
#
# Usage: check-licenses.sh [licenses-file]
# Test overrides: ZCLACK_RESOLVED_FILES (colon-separated list of Package.resolved files; set to
# an empty string for none), ZCLACK_WORKSPACE_STATE (path to workspace-state.json) and
# ZCLACK_MODELS_IDENTITIES (models.json, the importable models; each needs a register row).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
LICENSES="${1:-$ROOT/THIRD_PARTY_LICENSES.md}"
WORKSPACE_STATE="${ZCLACK_WORKSPACE_STATE:-$ROOT/build/DerivedData.noindex/SourcePackages/workspace-state.json}"
IDENTITIES="${ZCLACK_MODELS_IDENTITIES:-$ROOT/Tools/models/models.json}"
if [[ -n "${ZCLACK_RESOLVED_FILES+set}" ]]; then RESOLVED_OVERRIDE=1; else RESOLVED_OVERRIDE=0; fi

python3 -I - "$ROOT" "$LICENSES" "$WORKSPACE_STATE" "$RESOLVED_OVERRIDE" "${ZCLACK_RESOLVED_FILES:-}" "$IDENTITIES" <<'PY'
import json, os, re, sys

root, licenses_path, workspace_state, override, override_list, identities_path = sys.argv[1:7]
failed = False

def fail(msg):
    global failed
    failed = True
    print(f"FAIL  {msg}")

def normalize(url):
    u = url.strip().lower().rstrip("/")
    u = u.removesuffix(".git").rstrip("/")
    m = re.fullmatch(r"(?:ssh://)?[^@/:]+@([^:/]+)[:/](.+)", u)   # git@host:owner/name, ssh://git@host/owner/name
    if m:
        return f"{m.group(1)}/{m.group(2)}"
    u = re.sub(r"^[a-z+]+://", "", u)                              # https://, git://, git+https://
    u = re.sub(r"^[^@/]+@", "", u)                                 # user@host/...
    return u

def is_local(location):
    return location.startswith(("/", ".", "~", "file:"))

# Packages to verify: (normalized URL, resolved version) -> list of where it came from.
packages = {}

def add(url, state, origin):
    # A package pinned to a branch or a commit has no version: its short revision counts.
    state = state if isinstance(state, dict) else {}
    version = state.get("version") or str(state.get("revision") or "")[:7]
    packages.setdefault((normalize(url), version), []).append(origin)

def read_resolved(path):
    rel = os.path.relpath(path, root)
    try:
        data = json.load(open(path, encoding="utf-8"))
    except Exception as e:
        fail(f"cannot read {rel}: {e}"); return
    version = data.get("version")
    if version == 1:
        pins = data.get("object", {}).get("pins")
        if not isinstance(pins, list):
            fail(f"{rel}: v1 file without object.pins"); return
        for pin in pins:
            url = pin.get("repositoryURL")
            if not url:
                fail(f"{rel}: v1 pin without repositoryURL: {pin}")
            elif not is_local(url):
                add(url, pin.get("state"), rel)
    elif version in (2, 3):
        pins = data.get("pins")
        if not isinstance(pins, list):
            fail(f"{rel}: v{version} file without pins"); return
        for pin in pins:
            kind, location = pin.get("kind"), pin.get("location", "")
            if kind == "remoteSourceControl" and location:
                add(location, pin.get("state"), rel)
            elif kind in ("localSourceControl", "fileSystem"):
                continue
            else:
                fail(f"{rel}: unsupported pin (kind={kind!r}, location={location!r})")
    else:
        fail(f"{rel}: unknown Package.resolved format (version={version!r})")

if override == "1":
    resolved = [p for p in override_list.split(":") if p]
else:
    resolved = []
    for top in ("Packages", "Tools"):
        for dirpath, dirnames, filenames in os.walk(os.path.join(root, top)):
            dirnames[:] = sorted(d for d in dirnames
                                 if d != ".build" and os.path.join(dirpath, d) != os.path.join(root, "build"))
            if "Package.resolved" in filenames:
                resolved.append(os.path.join(dirpath, "Package.resolved"))
for path in sorted(resolved):
    read_resolved(path)

# The app's own resolution, as Xcode resolved it for the last build.
if not os.path.isfile(workspace_state):
    fail(f"{workspace_state} not found; run Tools/ci/build-app.sh first")
else:
    rel = os.path.relpath(workspace_state, root)
    try:
        deps = json.load(open(workspace_state, encoding="utf-8"))["object"]["dependencies"]
        assert isinstance(deps, list)
    except Exception:
        fail(f"{rel}: unknown workspace-state format (no object.dependencies list)")
        deps = []
    for dep in deps:
        ref = dep.get("packageRef", {})
        kind, location = ref.get("kind"), ref.get("location", "")
        if kind == "remoteSourceControl" and location:
            state = dep.get("state")
            add(location, state.get("checkoutState") if isinstance(state, dict) else None, rel)
        elif kind in ("fileSystem", "localSourceControl", "root"):
            continue
        else:
            fail(f"{rel}: unsupported package reference (kind={kind!r}, location={location!r})")

if not packages:
    fail("no remote packages found in any input; nothing was checked")

# Source URLs from the register's table rows, each with the Version columns of its rows.
try:
    lines = open(licenses_path, encoding="utf-8").read().splitlines()
except Exception as e:
    fail(f"cannot read {licenses_path}: {e}"); lines = []
listed = {}
for line in lines:
    if line.lstrip().startswith("|"):
        cells = line.strip().strip("|").split("|")
        for url in re.findall(r"https://[^\s|<>()\[\]`]+", line):
            listed.setdefault(normalize(url.rstrip(".,;")), []).append(cells[1] if len(cells) > 1 else "")

for url, version in sorted(packages):
    origins = ", ".join(sorted(set(packages[url, version])))
    if url not in listed:
        fail(f"{url} has no row in {os.path.basename(licenses_path)} (from {origins})")
    elif not version:
        fail(f"{url} has no version or revision (from {origins})")
    elif not any(re.search(r"(?<![\w.-])" + re.escape(version) + r"(?![\w-]|\.\w)", v) for v in listed[url]):
        fail(f"{url} is at {version}, but its row in {os.path.basename(licenses_path)} names another version: "
             f"check the license of {version}, then update the row (from {origins})")
    else:
        print(f"PASS  {url} {version} (from {origins})")

# Importable models (ADR-016): every model in models.json needs a register row whose Component
# starts with its display name and whose License column names its license. Adding a model to the
# import manifest therefore needs a register row too (and, per ADR-016, the owner's approval).
rows = [[c.strip() for c in line.strip().strip("|").split("|")]
        for line in lines if line.lstrip().startswith("|")]
try:
    models = json.load(open(identities_path, encoding="utf-8"))["models"]
    assert isinstance(models, list) and models
except Exception as e:
    fail(f"cannot read the model list {identities_path}: {e}"); models = []
for model in models:
    name, lic = str(model.get("displayName", "")).strip(), str(model.get("license", "")).strip()
    if not name or not lic:
        fail(f"model {model.get('id')!r} in models.json has no displayName or license"); continue
    matches = [r for r in rows if len(r) >= 4 and r[0].startswith(name)]
    if not matches:
        fail(f"importable model {name} has no row in {os.path.basename(licenses_path)}"); continue
    pattern = r"(?<![\w.-])" + re.escape(lic) + r"(?![\w.-])"
    if any(re.search(pattern, r[3]) for r in matches):
        print(f"PASS  importable model {name} is registered under {lic}")
    else:
        fail(f"importable model {name}: register row does not name its license {lic}")

sys.exit(1 if failed else 0)
PY
