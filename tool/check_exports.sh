#!/usr/bin/env bash
# The shipped engine exports only what the Dart bindings call. The office crate
# has a C API of its own (`office_*`) that nothing here calls; none of it may be
# among the exports of a library or of the web module.
#
# Usage: check_exports.sh <file>...
#   <file>  a .dylib or host .so, an Android .apk (its engine libraries), or
#           the .wasm parts of one module, in order.

set -euo pipefail

# shellcheck source=tool/build_lib.sh
source "$(cd "$(dirname "$0")" && pwd)/build_lib.sh"

fail() { echo "Error: $1" >&2; exit 1; }

[ $# -gt 0 ] || fail "usage: check_exports.sh <file>..."

TMP=$(mktemp -d)
trap 'rm -rf "${TMP:?}"' EXIT

# The exported names of one native library, without Mach-O's leading `_`.
native_names() {
  case "$1" in
    *.dylib) nm -gU "$1" ;;
    *)
      if [ -n "${NDK_NM:-}" ]; then
        "$NDK_NM" -D --defined-only "$1"
      else
        nm -D --defined-only "$1"
      fi
      ;;
  esac | sed -n 's/^.* [A-Za-z] _\{0,1\}//p'
}

# The names in the export section of the module in file $1.
wasm_names() {
  python3 -I - "$1" <<'PY'
import sys

data = open(sys.argv[1], "rb").read()
if data[:4] != b"\0asm":
    sys.exit(f"{sys.argv[1]}: not a wasm module")


def number(at):
    value = shift = 0
    while True:
        byte = data[at]
        at += 1
        value |= (byte & 0x7F) << shift
        shift += 7
        if byte < 0x80:
            return value, at


at = 8
while at < len(data):
    section = data[at]
    size, at = number(at + 1)
    if section == 7:
        count, entry = number(at)
        for _ in range(count):
            length, entry = number(entry)
            print(data[entry : entry + length].decode())
            _, entry = number(entry + length + 1)
    at += size
PY
}

# $1 = what the names came from, $2 = the file holding them.
judge() {
  local total banned
  total=$(wc -l < "$2" | tr -d ' ')
  [ "$total" -gt 0 ] || fail "$1: no exports read"
  banned=$(grep -c '^office_' "$2" || true)
  if [ "$banned" -gt 0 ]; then
    grep '^office_' "$2" | sed -n 1,10p >&2
    fail "$1: $banned office_* names are exported (of $total)"
  fi
  echo "$1: $total exports, no office_*"
}

case "$1" in
  *.wasm)
    cat "$@" > "$TMP/module.wasm"
    wasm_names "$TMP/module.wasm" > "$TMP/names"
    judge "$(basename "$1")" "$TMP/names"
    ;;
  *.apk)
    ANDROID_NDK_DIR="${ANDROID_NDK:-${ANDROID_NDK_HOME:-}}"
    if [ -z "$ANDROID_NDK_DIR" ] && [ -n "${ANDROID_HOME:-}" ]; then
      ANDROID_NDK_DIR=$(latest_version_subdir "$ANDROID_HOME/ndk")
    fi
    [ -n "$ANDROID_NDK_DIR" ] || fail "NDK not found. Set ANDROID_NDK or install the NDK."
    NDK_NM=$(find "$ANDROID_NDK_DIR/toolchains/llvm/prebuilt" \
      -name 'llvm-nm' -o -name 'llvm-nm.exe' 2>/dev/null | sed -n 1p)
    [ -n "$NDK_NM" ] || fail "NDK llvm-nm not found under $ANDROID_NDK_DIR"
    bash "$(dirname "$0")/ci_tool.sh" tool/ci/unpack_zip.sh "$1" "$TMP" 'lib/*'
    checked=0
    while IFS= read -r so; do
      native_names "$so" > "$TMP/names"
      judge "$(basename "$(dirname "$so")")/$(basename "$so")" "$TMP/names"
      checked=$((checked + 1))
    done < <(find "$TMP/lib" -name 'libpdf_manipulator_engine.so')
    [ "$checked" -gt 0 ] || fail "$1: no engine library in it"
    ;;
  *)
    for library in "$@"; do
      native_names "$library" > "$TMP/names"
      judge "$(basename "$library")" "$TMP/names"
    done
    ;;
esac
