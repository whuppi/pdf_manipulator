#!/usr/bin/env bash
# Runs Dart for the support tool from the package root, where `fvm dart` finds
# .fvmrc. The shared support.sh changes folder into its own tree (in CI that is
# the action checkout outside the package) before it runs pub get or the tool.
# For `pub get`, the target folder is the caller's, passed with -C.
set -euo pipefail

orig="$PWD"
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$root"
args=("$@")
n=${#args[@]}
if [ "$n" -ge 2 ] && [ "${args[$((n - 2))]}" = pub ] && [ "${args[$((n - 1))]}" = get ]; then
  exec "$@" -C "$orig"
fi
exec "$@"
