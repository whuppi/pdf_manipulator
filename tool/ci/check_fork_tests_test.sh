#!/usr/bin/env bash
# Tests check_fork_tests.sh on throwaway engine forks. Run by `make test-guards`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; [ ! -f "$dir/out" ] || cat "$dir/out" >&2; exit 1; }

g() {
  local repo="$1"; shift
  git -C "$repo" -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false -c tag.gpgsign=false "$@"
}

# A fork as upstream left it, tagged $3, on branch `work`.
fork() {
  local repo="$dir/$1" tag="$2"
  mkdir -p "$repo/src" "$repo/tests"
  printf 'fn a() {}\n#[test]\nfn t() {}\n' > "$repo/src/lib.rs"
  printf '#[test]\nfn upstream() {}\n' > "$repo/tests/upstream.rs"
  git init -q -b work "$repo"
  g "$repo" add -A
  g "$repo" commit -q -m upstream
  g "$repo" tag "$tag"
}

tree() {
  rm -rf "$dir/pkg"
  mkdir -p "$dir/pkg/tool"
  cp "$here/../check_fork_tests.sh" "$here/../build_lib.sh" "$dir/pkg/tool/"
  printf '{ "baseTag": "v9.0.0" }\n' > "$dir/pkg/build.json"
  printf '# vendor path\tbase tag\nvendor/office_oxide\tv1.0.0\n' > "$dir/pkg/tool/fork_notices.tsv"
  fork pkg/vendor/pdf_oxide v9.0.0
  fork pkg/vendor/office_oxide v1.0.0
}

run() { (cd "$dir/pkg" && bash tool/check_fork_tests.sh) > "$dir/out" 2>&1; }
passes() { run || fail "$1: it failed"; }
# fails <case> <text the output must hold>...
fails() {
  local name="$1"; shift
  if run; then fail "$name: it passed"; fi
  local text
  for text in "$@"; do
    grep -qF -- "$text" "$dir/out" || fail "$name: no '$text' in the output"
  done
}

pdf="$dir/pkg/vendor/pdf_oxide"

tree
passes "bases from build.json and fork_notices.tsv"

# The branch name outranks build.json: at v9.1.0 the second test is upstream's.
tree
printf '#[test]\nfn second() {}\n' >> "$pdf/src/lib.rs"
g "$pdf" commit -q -am "upstream 9.1.0"
g "$pdf" tag v9.1.0
fails "a second test on a branch that names no base" "vendor/pdf_oxide/src/lib.rs"
g "$pdf" switch -q -c name/9.1.0-patches
passes "the base from the branch name"

tree
printf '{ "baseTag": "v0.0.0" }\n' > "$dir/pkg/build.json"
fails "a tag the fork does not hold" "vendor/pdf_oxide" "v0.0.0"

tree
printf '# vendor path\tbase tag\n' > "$dir/pkg/tool/fork_notices.tsv"
fails "a fork with no base" "vendor/office_oxide" "fork_notices.tsv"

tree
rm -rf "$dir/pkg/vendor/office_oxide"
fails "a fork that is not checked out" "vendor/office_oxide"

# A checkout without the tag, as CI's shallow submodules are, fetches it.
tree
git clone -q --depth=1 --no-tags "file://$pdf" "$dir/shallow"
rm -rf "$pdf"
mv "$dir/shallow" "$pdf"
g "$dir/pkg/vendor/pdf_oxide" remote set-url origin "file://$dir/upstream"
rm -rf "$dir/upstream"
fork upstream v9.0.0
passes "a tag fetched from origin"

tree
printf '#[test]\nfn ours() {}\n' >> "$pdf/src/lib.rs"
fails "a test added to upstream code" "vendor/pdf_oxide/src/lib.rs" "1 #[test] added"

tree
mkdir -p "$pdf/src/editor"
printf '#[test]\nfn ours() {}\n' > "$pdf/src/editor/new.rs"
g "$pdf" add -A
fails "a test in a file of ours outside host/" "vendor/pdf_oxide/src/editor/new.rs"

tree
printf 'fn ours() {}\n' > "$pdf/tests/ours.rs"
g "$pdf" add -A
g "$pdf" commit -q -m ours
fails "a file added under tests/" "tests/ours.rs"

echo "check_fork_tests_test: ok"
