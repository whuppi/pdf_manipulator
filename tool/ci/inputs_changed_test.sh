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
mkdir -p tool
printf 'RUST_VERSION="1.93"\nPANA_VERSION="0.22"\n' > tool/versions.env
echo a > vendor/x/a.rs; echo '{}' > build.json; echo a > lib/a.dart; echo a > docs/a.md
g add -A; g commit -qm root

fails=0
check() { # name, expected, base, head
  local got
  got=$(bash "$script" .github/workflows/w.yml pull_request "$3" "$4" 2>/dev/null || echo error)
  if [ "$got" = "$2" ]; then echo "ok   $1"; else echo "FAIL $1: expected $2, got $got"; fails=$((fails + 1)); fi
}
commit() { g add -A; g commit -qm "$1"; git rev-parse HEAD; }

root=$(git rev-parse HEAD)
sed -i.bak 's/0.22/0.23/' tool/versions.env && rm tool/versions.env.bak
pana=$(commit pana)
check "a pin no build reads" false "$root" "$pana"
sed -i.bak 's/1.93/1.94/' tool/versions.env && rm tool/versions.env.bak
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
