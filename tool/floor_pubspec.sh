#!/usr/bin/env bash
# shellcheck shell=bash
# ────────────────────────────────────────────────────────────────────
# floor_pubspec.sh — pubspec.yaml on stdin, without the dev dependencies a
# floor check does not need, on stdout.
#
# A floor check runs on the oldest Dart the package supports, and no
# consumer resolves dev dependencies. Some of them need a newer Dart than
# that floor (the barrel guard's analyzer), so they are dropped; the test
# runner and the lint set the analysis options include are kept.
#
# Used by the CI floor job (before its SDK resolves the pubspec) and by
# tool/floor_finder.dart. Every dev dependency is a one-line entry.
# ────────────────────────────────────────────────────────────────────
set -euo pipefail

awk '
  /^[^ #]/ { dev = ($0 ~ /^dev_dependencies:/) }
  dev && /^  [a-z_][a-z0-9_]*:/ {
    name = $1
    sub(/:$/, "", name)
    if (name != "test" && name != "lints") next
  }
  { print }
'
