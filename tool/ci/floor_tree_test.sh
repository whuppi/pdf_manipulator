#!/usr/bin/env bash
# Tests floor_tree.sh on a throwaway tree. Run by `make test-guards`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }

mkdir -p "$dir/tool/ci" "$dir/example" "$dir/example_trimmed"
cp "$here/floor_tree.sh" "$dir/tool/ci/"
cp "$here/../floor_pubspec.sh" "$dir/tool/"
printf 'FLUTTER_FLOOR_VERSION="3.38.1"\n' > "$dir/pins"
# The pin file is copied in whole: a script never writes versions.env.
cp "$dir/pins" "$dir/tool/versions.env"
printf '{\n  "flutter": "3.50.1"\n}\n' > "$dir/.fvmrc"
printf 'name: demo\ndev_dependencies:\n  analyzer: ^1.0.0\n  test: ^1.0.0\n' > "$dir/pubspec.yaml"
cp "$dir/pubspec.yaml" "$dir/before.yaml"

if (cd "$dir" && env -u CI bash tool/ci/floor_tree.sh) > "$dir/out" 2>&1; then
  fail "it ran outside CI"
fi
cmp -s "$dir/pubspec.yaml" "$dir/before.yaml" && [ -d "$dir/example" ] || fail "it changed the tree outside CI"

(cd "$dir" && CI=true bash tool/ci/floor_tree.sh)
[ "$(cat "$dir/.fvmrc")" = "$(printf '{\n  "flutter": "3.38.1"\n}')" ] || fail ".fvmrc: $(cat "$dir/.fvmrc")"
[ "$(cat "$dir/pubspec.yaml")" = "$(printf 'name: demo\ndev_dependencies:\n  test: ^1.0.0')" ] || fail "pubspec: $(cat "$dir/pubspec.yaml")"
[ ! -e "$dir/example" ] && [ ! -e "$dir/example_trimmed" ] || fail "the examples stayed"
echo "floor_tree_test: ok"
