#!/usr/bin/env bash
# release_flatten.sh <artifacts dir> <release dir> — the compile jobs' downloaded
# artifacts as one flat folder of release assets: bin-<platform>/<target>/<file>
# becomes <target>-<file>, and bin-wasm/wasm/<file> becomes wasm-<file>. The
# hand-written web worker is an asset too (wasm-executor_worker.js): the hook
# asks the release for it, and it comes from the checkout's web_assets/.
#
#   bash tool/ci/release_flatten.sh artifacts release   (from the package root)
set -euo pipefail

artifacts="${1:?usage: release_flatten.sh <artifacts dir> <release dir>}"
release="${2:?}"

mkdir -p "$release"
for runner in bin-macos bin-ios bin-android bin-linux bin-windows; do
  for pdir in "$artifacts/$runner"/*/; do
    [ -d "$pdir" ] || continue  # passes: release_check_assets.sh fails a missing file
    p=$(basename "$pdir")
    for lib in "$pdir"*; do
      [ -f "$lib" ] || continue  # passes: release_check_assets.sh fails a missing file
      cp "$lib" "$release/$p-$(basename "$lib")"
    done
  done
done
if [ -d "$artifacts/bin-wasm/wasm" ]; then
  for f in "$artifacts/bin-wasm/wasm"/*; do
    [ -f "$f" ] || continue  # passes: release_check_assets.sh fails a missing file
    cp "$f" "$release/wasm-$(basename "$f")"
  done
fi
cp web_assets/executor_worker.js "$release/wasm-executor_worker.js"
ls -lh "$release"
