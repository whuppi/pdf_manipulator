#!/usr/bin/env bash
# Fork notice wall (docs/UPDATING.md): a vendored fork keeps the licence and
# policy files of its upstream byte for byte, and says what it is.
#
# tool/fork_notices.tsv holds, for every file, the sha256 it has at the fork's
# base tag. Fails on:
#   - a .gitmodules path with no row (a new fork nobody registered)
#   - a row whose file is missing or whose bytes differ (a rebase that dropped
#     or rewrote a licence, or an upstream change in a policy file that
#     someone must read, then record here)
#   - a fork whose README does not open with the patch-marker banner that says
#     what the fork is
set -euo pipefail

cd "$(dirname "$0")/.."

table=tool/fork_notices.tsv
banner='<!-- ── pdf_manipulator patch: what this fork is ── -->'

if command -v sha256sum >/dev/null 2>&1; then
  sha256() { sha256sum < "$1" | cut -d' ' -f1; }
else
  sha256() { shasum -a 256 < "$1" | cut -d' ' -f1; }
fi

bad=0

while read -r _ path; do
  [ -n "$path" ] || continue
  if ! grep -q "^${path}"$'\t' "$table"; then
    echo "$path: no row in $table; list its licence files with their sha256 at the base tag"
    bad=1
  fi
  if [ ! -d "$path" ] || [ -z "$(ls -A "$path" 2>/dev/null)" ]; then
    echo "$path: the submodule is not checked out"
    bad=1
    continue
  fi
  if [ "$(head -n 1 "$path/README.md" 2>/dev/null)" != "$banner" ]; then
    echo "$path/README.md: the first line is not the fork banner ($banner)"
    bad=1
  fi
done < <(git config --file .gitmodules --get-regexp '^submodule\..*\.path$')

while IFS=$'\t' read -r path tag file expected; do
  case "$path" in '#'* | '') continue ;; esac
  if [ ! -f "$path/$file" ]; then
    echo "$path/$file: missing (base $tag)"
    bad=1
    continue
  fi
  actual=$(sha256 "$path/$file")
  if [ "$actual" != "$expected" ]; then
    echo "$path/$file: sha256 $actual, the table has $expected (base $tag)."
    echo "  Read what changed. A licence or policy change needs the user's decision;"
    echo "  then update the row."
    bad=1
  fi
done < "$table"

if [ "$bad" -ne 0 ]; then
  exit 1
fi
echo "fork notices OK"
