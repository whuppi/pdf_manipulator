#!/usr/bin/env bash
# inputs_changed.sh <workflow> <event> <base> <head> — prints `true` when the
# change base..head touches an input of <workflow>, `false` when it does not.
#
#   bash tool/ci/inputs_changed.sh .github/workflows/sizes.yml pull_request "$BASE" "$HEAD"
#
# The inputs are the workflow's own `on.<event>.paths` list, read with yq, so
# the list lives in one place. GitHub's path filter works per file, but
# tool/versions.env holds several pins and the builds read only RUST_VERSION
# (the compiler; the wasm tools are pinned in build.json): a change to that
# file counts only when its RUST_VERSION line changed. A bump of a pin no build
# reads (pana, nextest, the fuel probe's host toolchain) then queues nothing.
#
# A base that is empty, all zeros (the first push of a branch) or unknown to
# git counts as a change: when the diff cannot be read, the workflow runs.
# Globs in the list are `dir/**` or exact paths; any other shape is refused,
# so a new pattern cannot be matched wrongly without a red run.
set -euo pipefail

workflow="${1:?usage: inputs_changed.sh <workflow> <event> <base> <head>}"
event="${2:?}"
base="${3:-}"
head="${4:?}"

if [ -z "$base" ] || [ -z "${base//0/}" ] || ! git cat-file -e "$base^{commit}" 2>/dev/null; then
  echo true
  exit 0  # passes: an unknown base answers true, printed above
fi

patterns=$(yq ".on.${event}.paths[]" "$workflow")
[ -n "$patterns" ] || { echo "inputs_changed: $workflow has no on.$event.paths" >&2; exit 2; }

changed=$(git diff --name-only "$base" "$head")
while IFS= read -r pattern; do
  case "$pattern" in
    *'**')
      prefix="${pattern%\*\*}"
      case "$prefix" in *'*'*) echo "inputs_changed: unsupported pattern '$pattern'" >&2; exit 2 ;; esac
      hits=$(printf '%s\n' "$changed" | awk -v p="$prefix" 'index($0, p) == 1' | wc -l | tr -d ' ')
      ;;
    *'*'* | *'?'* | *'['*)
      echo "inputs_changed: unsupported pattern '$pattern'" >&2
      exit 2
      ;;
    tool/versions.env)
      hits=0
      if git diff "$base" "$head" -- tool/versions.env | grep -E '^[+-]RUST_VERSION=' >/dev/null; then hits=1; fi
      ;;
    *)
      hits=$(printf '%s\n' "$changed" | grep -cxF -- "$pattern" || true)
      ;;
  esac
  if [ "$hits" -gt 0 ]; then
    echo true
    exit 0  # passes: the answer is true, printed above
  fi
done <<< "$patterns"
echo false
