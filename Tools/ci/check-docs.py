#!/usr/bin/env python3
"""Checks the Markdown files: every relative link leads to a file that exists, every "#section"
to a heading that exists, and no image is loaded from another site (the documentation should not
make its readers contact one). Contacts nothing itself, so links to other sites are not checked.

Usage: check-docs.py <root> [file...]   (files relative to root; without any, git lists them)
"""
import os
import re
import subprocess
import sys

root = sys.argv[1]
files = sys.argv[2:] or subprocess.run(
    ["git", "-C", root, "ls-files", "-z", "--cached", "--others", "--exclude-standard", "*.md"],
    check=True, capture_output=True, text=True).stdout.split("\0")
files = sorted({f for f in files if f and os.path.isfile(os.path.join(root, f))})
# Plans quote whole files and commands as they were on their day.
RECORDS = "docs/records/plans/"


def prose(path):
    """The text without code, where a bracket is not a link and "#" is not a heading."""
    with open(os.path.join(root, path), encoding="utf-8") as f:
        text = f.read()
    return re.sub(r"^ *(```+|~~~+).*?^ *\1 *$", "", text, flags=re.S | re.M)


def anchors(path):
    """The names GitHub gives to a file's headings."""
    found, seen = set(), {}
    for heading in re.findall(r"^#{1,6} +(.+?) *#*$", prose(path), re.M):
        name = re.sub(r"!?\[([^\]]*)\]\([^)]*\)", r"\1", heading).replace("`", "").replace("*", "")
        name = re.sub(r"[^\w\- ]", "", name.strip().lower()).replace(" ", "-")
        count = seen.get(name, 0)
        seen[name] = count + 1
        found.add(f"{name}-{count}" if count else name)
    return found


known, links, failures = {}, 0, []
for path in files:
    text = prose(path)
    for image in re.findall(r"!\[[^\]]*\]\((https?://[^)\s]+)", text) + re.findall(
            r"<(?:img|source)\b[^>]*?\b(?:src|srcset)=\"(https?://[^\"]+)", text):
        failures.append(f"{path}: image from another site: {image}")
    if path.startswith(RECORDS):
        continue
    text = re.sub(r"`[^`\n]*`", "", text)
    targets = re.findall(r"\]\(([^)\s]+)\)", text) + re.findall(r"\b(?:href|src|srcset)=\"([^\"]+)\"", text)
    for target in targets:
        if re.match(r"[a-zA-Z][a-zA-Z0-9+.-]*:", target):
            continue
        links += 1
        name, _, section = target.partition("#")
        file = os.path.normpath(os.path.join(os.path.dirname(path), name)) if name else path
        if not os.path.exists(os.path.join(root, file)):
            failures.append(f"{path}: link to a missing file: {target}")
        elif section and file.endswith(".md"):
            if file not in known:
                known[file] = anchors(file)
            if section not in known[file]:
                failures.append(f"{path}: link to a missing section: {target}")

for failure in failures:
    print(f"FAIL  {failure}")
if not files:
    print("FAIL  no Markdown files found; nothing was checked")
elif not failures:
    print(f"PASS  {links} links between {len(files)} Markdown files")
sys.exit(1 if failures or not files else 0)
