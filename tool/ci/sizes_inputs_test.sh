#!/usr/bin/env bash
# Tests sizes_inputs.sh in a throwaway repository. Run by `make test-guards`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }

mkdir -p "$dir/.github/workflows" "$dir/lib/src/hook"
git -C "$dir" init -q
git -C "$dir" config user.email t@example.invalid
git -C "$dir" config user.name t
printf 'on:\n  pull_request:\n    paths:\n      - "lib/src/hook/**"\n' > "$dir/.github/workflows/sizes.yml"
git -C "$dir" add -A
git -C "$dir" commit -q -m one
base=$(git -C "$dir" rev-parse HEAD)
echo doc > "$dir/README.md"
git -C "$dir" add -A
git -C "$dir" commit -q -m two
docs=$(git -C "$dir" rev-parse HEAD)
echo code > "$dir/lib/src/hook/x.dart"
git -C "$dir" add -A
git -C "$dir" commit -q -m three
code=$(git -C "$dir" rev-parse HEAD)

run() { # run <event> <base> <head>: the value written
  : > "$dir/out"
  (cd "$dir" && EVENT="$1" BASE="$2" HEAD="$3" GITHUB_OUTPUT="$dir/out" bash "$here/sizes_inputs.sh" > /dev/null)
  cat "$dir/out"
}

[ "$(run pull_request "$base" "$docs")" = run=false ] || fail "a docs change measured"
[ "$(run pull_request "$docs" "$code")" = run=true ] || fail "an input change did not measure"
[ "$(run schedule '' "$code")" = run=true ] || fail "a schedule did not measure"
echo "sizes_inputs_test: ok"
