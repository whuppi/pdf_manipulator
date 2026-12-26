#!/usr/bin/env bash
# Moves to whuppi/ci's shared symbol check when the package takes the pin that
# has it.
#
# release_check_glibc.sh <release dir> — fails when a Linux library of the
# release needs more of the system than the floor of tool/versions.env
# (LINUX_GLIBC_FLOOR), which README.md states: a newer glibc, or a newer
# libgcc_s or libstdc++ than that glibc's oldest distributions ship. A library that needs more loads nowhere older, and the
# build that made it says nothing.
#
#   bash tool/ci/release_check_glibc.sh release
#
# Reads with readelf, else with objdump. READELF names another readelf than the
# one on PATH.
set -euo pipefail

release="${1:?usage: release_check_glibc.sh <release dir>}"
# shellcheck source=/dev/null  # runtime path; not followed at lint time
. "$(cd "$(dirname "$0")/.." && pwd)/versions.env"
floor="${LINUX_GLIBC_FLOOR:?tool/versions.env has no LINUX_GLIBC_FLOOR}"
# The newest versions libgcc_s.so.1 and libstdc++.so.6 define on the two
# oldest glibc 2.28 systems, debian:10 and almalinux:8 (x64 and arm64 alike);
# read with `objdump -p` from their version definitions.
gcc_floor=7.0.0
glibcxx_floor=3.4.25

# True when version $1 (X.Y[.Z]) is above $2, part by part.
above() {
  local -a a b
  local i
  IFS=. read -r -a a <<< "$1"
  IFS=. read -r -a b <<< "$2"
  for i in 0 1 2; do
    (( ${a[i]:-0} != ${b[i]:-0} )) && { (( ${a[i]:-0} > ${b[i]:-0} )); return; }  # passes: the status is the comparison's
  done
  return 1
}

# The versions of the symbols the library needs from the system.
needed() {
  if [ -n "${READELF:-}" ]; then
    "$READELF" -V "$1"
  elif command -v readelf > /dev/null; then
    readelf -V "$1"
  else
    objdump -T "$1"
  fi
}

# highest <family> <versions>: the highest <family>_X.Y in them, or nothing.
highest() {
  local v top=""
  for v in $(grep -oE "(^|[^A-Z_])$1_[0-9]+([.][0-9]+)+" <<< "$2" | sed "s/.*$1_//" || true); do
    if [ -z "$top" ] || above "$v" "$top"; then top="$v"; fi
  done
  printf '%s' "$top"
}

bad=0
found=0
for lib in "$release"/linux-*.so; do
  [ -f "$lib" ] || continue  # passes: no library at all fails at the end
  found=1
  name=$(basename "$lib")
  versions=$(needed "$lib") || { echo "::error::cannot read $lib" >&2; exit 1; }
  glibc=$(highest GLIBC "$versions")
  [ -n "$glibc" ] || { echo "::error::$name names no glibc version" >&2; exit 1; }
  summary="needs glibc $glibc"
  check() {
    local family="$1" have="$2" limit="$3"
    [ -n "$have" ] || return 0  # passes: the library asks for no version of this family
    if above "$have" "$limit"; then
      echo "::error::$name needs $family $have, above the $limit the package supports" >&2
      bad=1
    fi
  }
  gcc=$(highest GCC "$versions")
  glibcxx=$(highest GLIBCXX "$versions")
  [ -z "$gcc" ] || summary="$summary, libgcc $gcc"
  [ -z "$glibcxx" ] || summary="$summary, libstdc++ $glibcxx"
  echo "$name: $summary; the floor is glibc $floor"
  if above "$glibc" "$floor"; then
    echo "::error::$name needs glibc $glibc, above the $floor floor of tool/versions.env" >&2
    bad=1
  fi
  check GCC "$gcc" "$gcc_floor"
  check GLIBCXX "$glibcxx" "$glibcxx_floor"
  # A version with no number asks for a feature of the loader (GLIBC_ABI_DT_RELR
  # arrived in 2.36) or a private interface of one glibc.
  for other in $(grep -oE 'GLIBC_(ABI_[A-Z0-9_]+|PRIVATE)' <<< "$versions" | sort -u); do
    echo "::error::$name needs $other, which no glibc $floor has" >&2
    bad=1
  done
done
[ "$found" = 1 ] || { echo "::error::no Linux library in $release" >&2; exit 1; }
exit "$bad"
