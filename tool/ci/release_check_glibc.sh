#!/usr/bin/env bash
# release_check_glibc.sh <release dir> — fails when a Linux library of the
# release needs a newer glibc than README.md says the package runs on. A
# library that needs more loads nowhere older, and the build that made it says
# nothing.
#
#   bash tool/ci/release_check_glibc.sh release
#
# READELF names another readelf than the one on PATH.
set -euo pipefail

release="${1:?usage: release_check_glibc.sh <release dir>}"
readme="$(cd "$(dirname "$0")/../.." && pwd)/README.md"

floor=$(sed -nE 's/^\| Linux \|.*glibc ([0-9]+\.[0-9]+)\+.*/\1/p' "$readme")
[ -n "$floor" ] || { echo "::error::README.md's Linux row names no glibc floor" >&2; exit 1; }

# True when version $1 (X.Y) is above $2.
above() {
  local a1 a2 b1 b2
  IFS=. read -r a1 a2 <<< "$1"
  IFS=. read -r b1 b2 <<< "$2"
  (( a1 != b1 )) && { (( a1 > b1 )); return; }
  (( a2 > b2 ))
}

bad=0
found=0
for lib in "$release"/linux-*.so; do
  [ -f "$lib" ] || continue
  found=1
  # The versions of the symbols the library needs from the system.
  versions=$("${READELF:-readelf}" -V "$lib") || { echo "::error::readelf cannot read $lib" >&2; exit 1; }
  highest=0.0
  for v in $(grep -oE 'GLIBC_[0-9]+\.[0-9]+' <<< "$versions" | cut -d_ -f2 | sort -u); do
    if above "$v" "$highest"; then highest="$v"; fi
  done
  [ "$highest" != 0.0 ] || { echo "::error::$(basename "$lib") names no glibc version" >&2; exit 1; }
  echo "$(basename "$lib"): needs glibc $highest, README says $floor"
  if above "$highest" "$floor"; then
    echo "::error::$(basename "$lib") needs glibc $highest, above the $floor README.md states" >&2
    bad=1
  fi
done
[ "$found" = 1 ] || { echo "::error::no Linux library in $release" >&2; exit 1; }
exit "$bad"
