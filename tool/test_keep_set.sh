#!/usr/bin/env bash
# The engine's lib and integration tests on one keep-set, with the feature
# string the build hook would give that set, plus test-support and nothing else
# (test-support adds an observer and changes no result). It takes the id of a
# line of tool/keep_rows.tsv and no features, so a run cannot be given one that
# no build has.
#
# Usage: bash tool/test_keep_set.sh <id>
# Env:   DART             the Dart to run tool/keep_sets.dart with
#        CARGO            the cargo to run the tests with
#        NEXTEST_ARGS     extra nextest words, such as `--profile ci`
set -euo pipefail

cd "$(dirname "$0")/.."

id="${1:?usage: test_keep_set.sh <id of a line of tool/keep_rows.tsv>}"
if ! awk -F'\t' -v id="$id" '$1 == id { found = 1 } END { exit !found }' tool/keep_rows.tsv; then
  echo "test_keep_set: tool/keep_rows.tsv has no keep-set \"$id\"" >&2
  exit 64
fi

DART="${DART:-fvm dart}"
read -r -a profile <<< "${NEXTEST_ARGS:-}"
# Unquoted: the variable may hold two words, `fvm dart`.
features=$($DART tool/keep_sets.dart features native "$id")

echo "=== Rust: pdf_oxide, keep-set $id: $features,test-support ==="
"${CARGO:-cargo}" nextest run --no-fail-fast --config-file tool/nextest.toml \
  ${profile[@]+"${profile[@]}"} --lib --tests --manifest-path vendor/pdf_oxide/Cargo.toml \
  --no-default-features --features "$features,test-support"
