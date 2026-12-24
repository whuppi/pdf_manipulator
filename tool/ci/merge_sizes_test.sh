#!/usr/bin/env bash
# Tests merge_sizes.py on two throwaway parts. Run by `make test-guards`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }

mkdir -p "$dir/parts/sizes-a" "$dir/parts/sizes-b" "$dir/empty"
echo '{"a": 1, "shared": 1}' > "$dir/parts/sizes-a/.shake_sizes.json"
echo '{"b": 2, "shared": 2}' > "$dir/parts/sizes-b/.shake_sizes.json"

python3 -I "$here/merge_sizes.py" "$dir/parts" "$dir/out.json" > /dev/null
got=$(python3 -I -c 'import json,sys; print(sorted(json.load(open(sys.argv[1])).items()))' "$dir/out.json")
[ "$got" = "[('a', 1), ('b', 2), ('shared', 2)]" ] || fail "merged: $got"

if python3 -I "$here/merge_sizes.py" "$dir/empty" "$dir/none.json" > /dev/null 2>&1; then
  fail "no parts passed"
fi
[ ! -e "$dir/none.json" ] || fail "an empty record was written"
echo "merge_sizes_test: ok"
