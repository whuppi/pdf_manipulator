#!/bin/bash
# Run all static analysis: format + the shared Dart core (stamped from
# whuppi/ci) + Rust warnings.
# Called by: make analyze
# Run from package root.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PKG_ROOT="$(dirname "$SCRIPT_DIR")"

# SDK commands — REQUIRED, no fallback. The caller (the Makefile) passes them;
# a missing one fails loud, never guesses.
: "${DART:?analyze: DART must be set by the caller, e.g. fvm dart}"
: "${FLUTTER:?analyze: FLUTTER must be set by the caller, e.g. fvm flutter}"

# ── Resolve BEFORE formatting ───────────────────────────────────────
# `dart format`'s output depends on the file's resolved LANGUAGE
# VERSION (new "every-arg-on-its-line" style at >=3.7, old wrap style
# below). The language version comes from each package's pubspec SDK
# floor, read via .dart_tool/package_config.json. With no
# package_config (unresolved deps), the formatter falls back to the
# SDK's latest — a DIFFERENT style than a resolved package produces.
#
# So both packages MUST be resolved before either is formatted, and
# each package MUST be formatted from its own directory so the
# formatter reads ITS package_config. Resolving here also means the
# analyze steps below need no second pub get.
# Every Dart package of the repo but the root, derived from git so a new app
# or tool folder is analyzed the day it lands: example/, its test_support/,
# example_trimmed/, tool/bench/. vendor/ is upstream code.
PACKAGES=()
while IFS= read -r spec; do
  dir="$(dirname "$spec")"
  [ "$dir" = "." ] || PACKAGES+=("$dir")
done < <(cd "$PKG_ROOT" && git ls-files ':(glob)**/pubspec.yaml' | grep -v '^vendor/')

# A package whose pubspec depends on the Flutter SDK is resolved and analyzed
# with flutter, any other with dart.
uses_flutter() {
  grep -Eq '^[[:space:]]+sdk:[[:space:]]*flutter' "$PKG_ROOT/$1/pubspec.yaml"
}

echo "=== Dart: pub get (root + ${PACKAGES[*]}) ==="
$DART pub get --no-example
for pkg in "${PACKAGES[@]}"; do
  if uses_flutter "$pkg"; then
    ( cd "$PKG_ROOT/$pkg" && $FLUTTER pub get )
  else
    ( cd "$PKG_ROOT/$pkg" && $DART pub get )
  fi
done

# ── Dart formatting ─────────────────────────────────────────────────
# Locally: format in place (the gate fixes what it finds).
# CI: fail on any diff — unformatted code never lands unnoticed.
#
# Each package formatted from its own root so the resolved language
# version is the one its pubspec declares — identical output local and
# CI, regardless of either machine's default SDK.
echo "=== Dart: format ==="
format_pkg() {
  local pkg_dir="$1"; shift
  local targets=()
  for d in "$@"; do
    [ -e "$pkg_dir/$d" ] && targets+=("$d")
  done
  [ ${#targets[@]} -eq 0 ] && return 0
  if [ -n "${CI:-}" ]; then
    ( cd "$pkg_dir" && $DART format --set-exit-if-changed "${targets[@]}" )
  else
    ( cd "$pkg_dir" && $DART format "${targets[@]}" )
  fi
}
format_pkg "$PKG_ROOT" lib bin test tool hook
for pkg in "${PACKAGES[@]}"; do
  format_pkg "$PKG_ROOT/$pkg" lib bin test tool integration_test test_driver
done

# ── Shared Dart analysis core (whuppi/ci) ───────────────────────────
# Suppression-comment ban + dart analyze --fatal-infos over the package
# dirs, run from the release this package's workflows pin. Its single EXAMPLE_DIR
# is left empty: every package below is analyzed in its own folder.
ANALYZE_DIRS="lib bin test hook" EXAMPLE_DIR="" \
  DART="$DART" FLUTTER="$FLUTTER" bash "$SCRIPT_DIR/ci_tool.sh" tool/analyze_core.sh

for pkg in "${PACKAGES[@]}"; do
  echo "=== Dart: analyze $pkg ==="
  if uses_flutter "$pkg"; then
    ( cd "$PKG_ROOT/$pkg" && $FLUTTER analyze --fatal-infos )
  else
    ( cd "$PKG_ROOT/$pkg" && $DART analyze --fatal-infos )
  fi
done

# ── Rust analysis (warnings in our patched lines only) ──────────────

source "$SCRIPT_DIR/build_lib.sh"
ensure_jq  # cargo-warning filtering + build.json reads parse JSON via jq

NATIVE_FEATURES=$(json_get '.features.native')
WASM_FEATURES=$(json_get '.features.wasm')

# Filter cargo warnings to only lines we changed vs upstream base tag.
_filter_warnings() {
  local diff_text="$1"
  # Membership via temp file, not an associative array — macOS ships
  # bash 3.2, which doesn't have them.
  local changed_keys
  changed_keys=$(mktemp)
  local cur_file=""
  while IFS= read -r line; do
    case "$line" in
      "+++ b/"*)
        cur_file="${line#'+++ b/'}"
        ;;
      "@@"*)
        local start count
        start=$(sed -n 's/.*+\([0-9][0-9]*\).*/\1/p' <<< "$line")
        count=$(sed -n 's/.*+[0-9][0-9]*,\([0-9][0-9]*\).*/\1/p' <<< "$line")
        count=${count:-1}
        [ "$count" -eq 0 ] && count=1
        for (( i=start; i<start+count; i++ )); do
          echo "${cur_file}:${i}" >> "$changed_keys"
        done
        ;;
    esac
  done <<< "$diff_text"

  local warns=0 skipped=0
  while IFS= read -r json_line; do
    grep -q '"reason":"compiler-message"' <<< "$json_line" || continue
    grep -q '"level":"warning"' <<< "$json_line" || continue
    local span_file span_line msg_text
    # The primary span: the first may be only a label, such as the `impl` a
    # method that is never used sits in.
    span_file=$(jq -r 'first(.message.spans[] | select(.is_primary)).file_name // empty' <<< "$json_line" 2>/dev/null)
    span_line=$(jq -r 'first(.message.spans[] | select(.is_primary)).line_start // empty' <<< "$json_line" 2>/dev/null)
    msg_text=$(jq -r '.message.message // empty' <<< "$json_line" 2>/dev/null)
    if [ -z "$span_file" ] || [ -z "$span_line" ]; then
      skipped=$((skipped + 1))
      continue
    fi
    if grep -qxF "${span_file}:${span_line}" "$changed_keys"; then
      echo "  ${span_file}:${span_line}: ${msg_text}"
      warns=$((warns + 1))
    fi
  done

  rm -f "$changed_keys"
  if [ "$skipped" -gt 0 ]; then
    echo "  ($skipped warning(s) skipped — could not parse span)" >&2
  fi
  if [ "$warns" -gt 0 ]; then
    echo ""
    echo "${warns} warning(s) in our changed lines"
    return 1
  fi
}

# The upstream tag a fork's patches sit on. A patch branch names it
# (`<name>/X.Y.Z-patches`). On any other branch, and on CI's detached checkout,
# build.json names pdf_oxide's and tool/fork_notices.tsv every other fork's.
_base_tag() {
  local fork="$1" branch
  branch=$(git -C "$PKG_ROOT/vendor/$fork" rev-parse --abbrev-ref HEAD)
  if [[ "$branch" == */*-patches ]]; then
    branch="${branch##*/}"
    echo "v${branch%-patches}"
  elif [ "$fork" = pdf_oxide ]; then
    json_get '.baseTag'
  else
    awk -F'\t' -v path="vendor/$fork" \
      '$1 == path { print $2; found = 1; exit } END { exit !found }' \
      "$PKG_ROOT/tool/fork_notices.tsv" \
      || { echo "analyze: no base tag for vendor/$fork in tool/fork_notices.tsv" >&2; return 1; }
  fi
}

check_rust_warnings() {
  local crate_dir="$1" features="$2" extra_args="${3:-}"

  local base_tag
  base_tag=$(_base_tag "$(basename "$crate_dir")")

  cd "$crate_dir"

  # Without the tag there are no changed lines and every warning passes, so a
  # missing one is fetched (CI's submodules are shallow and hold no tags) and
  # a diff that fails fails the check.
  if ! git rev-parse -q --verify "refs/tags/$base_tag" >/dev/null; then
    git -c http.lowSpeedLimit=1000 -c http.lowSpeedTime=60 \
      fetch --quiet --depth=1 origin "refs/tags/$base_tag:refs/tags/$base_tag" \
      || { echo "analyze: $crate_dir has no tag $base_tag and it could not be fetched" >&2; return 1; }
  fi

  local diff_output
  # The tree cargo compiles, uncommitted edits included, so the lines match.
  diff_output=$(git diff --unified=0 "$base_tag" -- src/)

  local feature_flag=""
  if [ -n "$features" ]; then
    feature_flag="--features $features"
  fi

  cargo check --lib $extra_args $feature_flag \
    --message-format=json 2>/dev/null \
  | _filter_warnings "$diff_output"

  cd "$PKG_ROOT"
}

echo "=== Rust: check pdf_oxide warnings (native) ==="
check_rust_warnings "$PKG_ROOT/vendor/pdf_oxide" "$NATIVE_FEATURES" ""

echo "=== Rust: check pdf_oxide warnings (wasm) ==="
ensure_target wasm32-unknown-unknown
check_rust_warnings "$PKG_ROOT/vendor/pdf_oxide" "$WASM_FEATURES" \
  "--target wasm32-unknown-unknown --no-default-features"

echo "=== Rust: check office_oxide warnings ==="
check_rust_warnings "$PKG_ROOT/vendor/office_oxide" "" ""

echo "=== Rust: check tiny_skia warnings ==="
check_rust_warnings "$PKG_ROOT/vendor/tiny_skia" "" ""

echo "=== Rust: check ttf_parser warnings ==="
check_rust_warnings "$PKG_ROOT/vendor/ttf_parser" "" ""

echo ""
echo "=== All analysis passed ==="
