#!/usr/bin/env bash
# Runs one of whuppi/ci's tools from the tree of the release this package pins.
# Usage: bash tool/ci_tool.sh <tool path> [args…]. The tool path is relative to that
# tree, for example tool/lint_shell.sh, and the arguments are passed on unchanged.
#
# Usage: bash tool/ci_tool.sh --root prints the absolute path of that tree and nothing
# else on stdout, the tree fetched first exactly as for a tool. Use it for what is not
# a shell tool this wrapper runs: a Dart tool, which the package runs with its own Dart
# (`dart run "$(bash tool/ci_tool.sh --root)/tool/support_matrix/bin/support_matrix.dart"`), or a program a
# test config names on PATH, which the package puts there itself.
#
# The tree is taken from CI_TOOL_ROOT when it is set (actions/row-run sets it to the
# action's own checkout, so CI fetches nothing). Otherwise it is .ci-tool/<ref>/
# in the package, fetched once: the ref is the one after @ in the package's
# `uses: whuppi/ci/…@<ref>` lines, which must all agree, and `main` is refused. The
# tag is the trust anchor, the same tag those uses: lines already trust. A fetch
# records the commit the tag resolved to in .ci-tool/<ref>/.commit.
#
# Env: CI_TOOL_ROOT   the tree to run from; nothing is fetched
#      CI_TOOL_REFRESH=1  fetch the tag again, and refuse it when it now resolves to
#                     another commit than the one recorded (both are named)
#      CI_TOOL_URL    the repository to fetch (default https://github.com/whuppi/ci.git)
#
# Limits, in this block:
: "${CI_TOOL_STALL_LIMIT:=60}"   # seconds git may go without moving a byte before it ends a fetch
#
# It cannot use bounded, which lives in tool/ci/wait_lib.sh of the tree this script fetches, so the fetch is ended by git's own stall limit.
set -euo pipefail

usage() { echo "usage: bash tool/ci_tool.sh <tool path> [args…] | bash tool/ci_tool.sh --root" >&2; exit 2; }
[ $# -ge 1 ] || usage
if [ "$1" = --root ]; then
  [ $# -eq 1 ] || usage
  root_only=1
else
  tool="$1"
  shift
  case "$tool" in
    "" | /* | *..*) echo "ci_tool: the tool path must be relative to whuppi/ci's tree, with no .., not '$tool'" >&2; exit 2 ;;
  esac
fi

url="${CI_TOOL_URL:-https://github.com/whuppi/ci.git}"

# The pinned ref: every whuppi/ci uses: line of the package's workflows, one ref.
pinned_ref() {
  local f refs
  refs=""
  for f in .github/workflows/*.yml; do
    [ -f "$f" ] || continue  # passes: a pattern that matched no workflow; no pinned ref is refused below
    refs="$refs$(sed -E -n 's#^[[:space:]]*(-[[:space:]]+)?uses:[[:space:]]*whuppi/ci/[^@]*@([^[:space:]#]+).*#\2#p' "$f" | sed "s#^#$f|#")"$'\n'
  done
  refs=$(printf '%s' "$refs" | grep -v '^$' || true)
  if [ -z "$refs" ]; then
    echo "ci_tool: no whuppi/ci uses: line in .github/workflows/*.yml pins a ref; set CI_TOOL_ROOT to a checkout" >&2
    exit 1
  fi
  if [ "$(printf '%s\n' "$refs" | sed 's/^.*|//' | sort -u | grep -c .)" -gt 1 ]; then
    echo "ci_tool: the workflows pin whuppi/ci at more than one ref:" >&2
    printf '%s\n' "$refs" | sed 's/^/  /' >&2
    echo "  pin one release tag everywhere" >&2
    exit 1
  fi
  ref=$(printf '%s\n' "$refs" | sed -n 1p | sed 's/^.*|//')
  if [ "$ref" = main ]; then
    echo "ci_tool: refused: the workflows pin whuppi/ci at main, a moving ref, not a pin" >&2
    exit 1
  fi
}

# fetch_tag <ref> <dir>: checks the tag's tree out into <dir>/tree and sets
# fetched_commit to the commit the tag resolved to. The fetch is a shallow one of
# the tag alone, into <dir>/repo. Not run in a subshell: its exits must end the run.
fetch_tag() {
  local ref="$1" dir="$2"
  mkdir -p "$dir/tree"
  git init -q "$dir/repo"
  if ! git -C "$dir/repo" -c http.lowSpeedLimit=1000 -c http.lowSpeedTime="$CI_TOOL_STALL_LIMIT" \
      fetch -q --depth 1 "$url" "refs/tags/$ref"; then
    echo "ci_tool: the fetch of $ref from $url failed, or moved no bytes for CI_TOOL_STALL_LIMIT=$CI_TOOL_STALL_LIMIT seconds" >&2
    exit 1
  fi
  fetched_commit=$(git -C "$dir/repo" rev-parse --verify -q 'FETCH_HEAD^{commit}') || { echo "ci_tool: $ref is not a commit at $url" >&2; exit 1; }
  git -C "$dir/repo" --work-tree="$dir/tree" checkout -q -f FETCH_HEAD
  rm -rf "$dir/repo"
}

if [ -n "${CI_TOOL_ROOT:-}" ]; then
  tree="$CI_TOOL_ROOT"
  from="CI_TOOL_ROOT"
else
  pinned_ref
  tree=".ci-tool/$ref"
  from="pinned $ref"
  if [ ! -d "$tree" ] || [ -n "${CI_TOOL_REFRESH:-}" ]; then
    mkdir -p .ci-tool
    tmp=$(mktemp -d "$(pwd)/.ci-tool/.fetch.XXXXXX")
    trap 'rm -rf "$tmp"' EXIT
    fetch_tag "$ref" "$tmp"
    if [ -d "$tree" ]; then
      recorded=$(cat "$tree/.commit" 2>/dev/null || true)
      if [ "$recorded" != "$fetched_commit" ]; then
        echo "ci_tool: refused: $ref now resolves to $fetched_commit, but $tree was fetched at ${recorded:-no recorded commit}; the tag moved. Remove $tree to fetch it again." >&2
        exit 1
      fi
    else
      printf '%s\n' "$fetched_commit" > "$tmp/tree/.commit"
      mv "$tmp/tree" "$tree"
    fi
    rm -rf "$tmp"
    trap - EXIT
  fi
fi

if [ -n "${root_only:-}" ]; then
  [ -d "$tree" ] || { echo "ci_tool: $tree is not a folder ($from)" >&2; exit 1; }
  (cd "$tree" && pwd -P)
  exit 0  # passes: --root was asked for and is printed
fi

path="$tree/$tool"
[ -f "$path" ] || { echo "ci_tool: $tool is not in $tree ($from)" >&2; exit 1; }
echo "ci_tool: $tool from $tree ($from)" >&2
case "$tool" in
  *.sh) exec bash "$path" "$@" ;;
  *) exec "$path" "$@" ;;
esac
