#!/usr/bin/env bash
# Offline test of keep_alive.sh: with its stop file already present it returns
# at once and names that file on its first line.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir="$(mktemp -d)"
trap 'rm -rf "$dir"' EXIT

touch "$dir/stop"
out="$(bash "$here/keep_alive.sh" "$dir/stop")"
case "$out" in
  *"Touch $dir/stop to end."*) ;;
  *) echo "FAIL: no stop-file line in: $out" >&2; exit 1 ;;
esac
echo "keep_alive_test: PASS"
