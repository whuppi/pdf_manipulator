#!/usr/bin/env bash
# sizes_inputs.sh — whether the Sizes workflow has anything to measure: a pull
# request runs it when the diff touches one of its inputs, any other event
# always. Writes run=true|false to GITHUB_OUTPUT.
#
#   EVENT=<event> BASE=<sha> HEAD=<sha> bash tool/ci/sizes_inputs.sh
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
run=true
if [ "${EVENT:?}" = pull_request ]; then
  run=$(bash "$here/inputs_changed.sh" .github/workflows/sizes.yml pull_request "${BASE:-}" "${HEAD:?}")
fi
echo "inputs changed: $run"
echo "run=$run" >> "${GITHUB_OUTPUT:?}"
