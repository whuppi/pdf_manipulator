#!/usr/bin/env bash
# Proves tool/ci/inputs_changed.sh in a throwaway repo: which changes count as
# an input of a workflow, and that an unreadable base or an unknown pattern
# never reads as "no change". Run by `make test-guards`.
set -euo pipefail

script="$(cd "$(dirname "$0")" && pwd)/inputs_changed.sh"
repo=$(mktemp -d)
trap 'rm -rf "$repo"' EXIT
cd "$repo"
git init -q -b main
g() { git -c user.name=t -c user.email=t@t "$@"; }

mkdir -p .github/workflows vendor/x lib docs
cat > .github/workflows/w.yml <<'EOF'
on:
  pull_request:
    paths:
      - 'vendor/**'
      - 'build.json'
      - 'tool/versions.env'
EOF
# The pin file lives only in the index: the test is about history, and the
# throwaway tree never holds a sourced file that set_kv did not write.
pins() { # RUST_VERSION PANA_VERSION
  local blob
  blob=$(printf 'RUST_VERSION="%s"\nPANA_VERSION="%s"\n' "$1" "$2" | git hash-object -w --stdin)
  git update-index --add --cacheinfo 100644 "$blob" tool/versions.env
}
pins 1.93 0.22
echo a > vendor/x/a.rs; echo '{}' > build.json; echo a > lib/a.dart; echo a > docs/a.md
g add -A -- . ':(exclude)tool/versions.env'; g commit -qm root

fails=0
check() { # name, expected, base, head
  local got
  got=$(bash "$script" .github/workflows/w.yml pull_request "$3" "$4" 2>/dev/null || echo error)
  if [ "$got" = "$2" ]; then echo "ok   $1"; else echo "FAIL $1: expected $2, got $got"; fails=$((fails + 1)); fi
}
commit() { g add -A -- . ':(exclude)tool/versions.env'; g commit -qm "$1"; git rev-parse HEAD; }

root=$(git rev-parse HEAD)
pins 1.93 0.23
pana=$(commit pana)
check "a pin no build reads" false "$root" "$pana"
pins 1.94 0.23
rust=$(commit rust)
check "RUST_VERSION" true "$pana" "$rust"
echo b > lib/a.dart; echo b > docs/a.md
other=$(commit other)
check "files outside the list" false "$rust" "$other"
echo b > vendor/x/a.rs
vend=$(commit vendor)
check "a file under dir/**" true "$other" "$vend"
echo '{"a":1}' > build.json
exact=$(commit exact)
check "an exact path" true "$vend" "$exact"
mkdir -p vendorish; echo a > vendorish/a
near=$(commit near)
check "a sibling sharing the prefix" false "$exact" "$near"
check "an all-zero base" true 0000000000000000000000000000000000000000 "$near"
check "an empty base" true "" "$near"
check "an unknown base" true deadbeefdeadbeefdeadbeefdeadbeefdeadbeef "$near"
printf "      - 'lib/*.dart'\n" >> .github/workflows/w.yml
check "an unsupported pattern" error "$exact" "$near"

[ "$fails" = 0 ] || { echo "inputs_changed_test: $fails failed" >&2; exit 1; }
echo "inputs_changed_test: all passed"
