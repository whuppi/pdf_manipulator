#!/usr/bin/env bash
# release_check_assets.sh <release dir> — fails, naming each, when an asset a
# release ships is missing from the folder, or the folder holds a file no user's
# build hook or setup command asks for. tool/release_assets.tsv is the list.
#
#   bash tool/ci/release_check_assets.sh release
set -euo pipefail

release="${1:?usage: release_check_assets.sh <release dir>}"
table="$(dirname "$0")/../release_assets.tsv"

# The asset column of every row that names a file.
expected=()
while IFS=$'\t' read -r asset _; do
  case "$asset" in '' | '#'* | -) continue ;; esac
  expected+=("$asset")
done < "$table"
[ "${#expected[@]}" -gt 0 ] || { echo "::error::$table names no asset" >&2; exit 1; }
missing=()
for f in "${expected[@]}"; do
  [ -f "$release/$f" ] || missing+=("$f")
done
if [ "${#missing[@]}" -gt 0 ]; then
  echo "::error::Missing binaries: ${missing[*]}" >&2
  exit 1
fi
extra=()
for f in "$release"/*; do
  name=$(basename "$f")
  case " ${expected[*]} " in
    *" $name "*) ;;
    *) extra+=("$name") ;;
  esac
done
if [ "${#extra[@]}" -gt 0 ]; then
  echo "::error::Files no release asset names: ${extra[*]}" >&2
  exit 1
fi
echo "All ${#expected[@]} binaries present"
bash "$(dirname "$0")/release_check_glibc.sh" "$release"
