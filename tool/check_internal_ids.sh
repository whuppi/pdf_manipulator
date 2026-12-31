#!/usr/bin/env bash
# Internal id wall: the workspace tracks its tasks, decisions and plans under
# short ids (a letter, a hyphen and a number). They mean nothing to a reader of
# this repo, so none may appear in a comment, a doc, a test name or a message
# that ships. A comment gives the reason in words instead.
#
# What is read:
#   - every tracked file of the package (and, as it is not a tracked file,
#     every file not yet committed), except the exclusions below;
#   - the fork's own code: every file under vendor/pdf_oxide/src/host/, and in
#     every other fork file the lines between the `pdf_manipulator patch`
#     markers. The rest of the fork is upstream's text, which we do not edit
#     for this.
#
# What is not read, and why:
#   - lockfiles (*.lock): crate and package names and checksums, never prose.
#   - the vendor/ folders as a package path: they are submodules of their own;
#     the fork's part is read through its own list above, and the other
#     vendored crates are upstream text.
#   - binary files: they hold no comment.
# No real token that merely looks like an id (such as the P-256 curve, which
# is upper case) matches the pattern, so no other exclusion is needed; a file
# that gains one lists it here with its reason.
set -euo pipefail

cd "$(dirname "$0")/.."

exec python3 -I - <<'PY'
import re
import subprocess
import sys

ID = re.compile(r"\b[tdpu]-[0-9]+\b")
START = "pdf_manipulator patch"
END = "end pdf_manipulator patch"


def listing(cwd):
    out = subprocess.run(
        ["git", "ls-files", "-z", "--cached", "--others", "--exclude-standard"],
        cwd=cwd, check=True, capture_output=True,
    ).stdout
    return [p for p in out.decode().split("\0") if p]


def lines_of(path):
    try:
        data = open(path, "rb").read()
    except (IsADirectoryError, FileNotFoundError):
        return None
    if b"\0" in data:
        return None
    return data.decode("utf-8", "replace").splitlines()


hits = []

for rel in listing("."):
    if rel.endswith(".lock") or rel.startswith("vendor/"):
        continue
    lines = lines_of(rel)
    if lines is None:
        continue
    hits += [(rel, n, l) for n, l in enumerate(lines, 1) if ID.search(l)]

fork = "vendor/pdf_oxide"
for rel in listing(fork):
    if rel.endswith(".lock"):
        continue
    lines = lines_of(f"{fork}/{rel}")
    if lines is None:
        continue
    whole = rel.startswith("src/host/")
    inside = False
    for n, l in enumerate(lines, 1):
        if END in l:
            inside = False
        elif START in l:
            inside = True
        if (whole or inside) and ID.search(l):
            hits.append((f"{fork}/{rel}", n, l))

if hits:
    print("check_internal_ids: an internal id in a file that ships; write the reason in words instead:")
    for rel, n, l in hits:
        print(f"  {rel}:{n}: {l.strip()[:150]}")
    sys.exit(1)
print("check_internal_ids: clean")
PY
