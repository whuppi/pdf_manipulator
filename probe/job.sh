#!/usr/bin/env bash
# One phone job. $1: `alone`, the Asyncify suites in a fresh browser; `noomg`,
# the same with the optimising WebAssembly compiler off; `fresh`, the other two
# modes first and the phone booted again before Asyncify.
set -u
job="$1"

suite() { # mode [make words...]
  local mode="$1"
  shift
  "${MAKE:-make}" -o web_assets/pdf_manipulator_engine_bg.0.wasm \
    -o web_assets/pdf_manipulator_engine_asyncify_bg.0.wasm \
    "test-ops-$mode" TEST_ARGS="-r expanded" "$@" 2>&1 |
    tee -a probe-run.log |
    grep -E 'All tests|Some tests|^TRAP|WASM init failed|census after|PROBE PAGE' | cut -c1-600
}

safari() { # [NAME=value for the page processes]
  xcrun simctl terminate booted com.apple.mobilesafari >/dev/null 2>&1 || true
  sleep 5
  env "$@" xcrun simctl launch booted com.apple.mobilesafari >/dev/null || echo "launch failed"
  sleep 5
}

case "$job" in
  alone)
    safari X=1
    suite asyncify
    ;;
  noomg)
    safari SIMCTL_CHILD___XPC_JSC_useOMGJIT=0 SIMCTL_CHILD_JSC_useOMGJIT=0
    suite asyncify WEB_LIMIT=3200
    ;;
  fresh)
    suite opfs
    suite atomics
    udid="$(xcrun simctl list devices booted -j |
      python3 -I -c 'import json,sys; print(next(d["udid"] for v in json.load(sys.stdin)["devices"].values() for d in v))')"
    echo "=== REBOOT $udid" | tee -a probe-run.log
    xcrun simctl shutdown "$udid"
    xcrun simctl boot "$udid"
    xcrun simctl bootstatus "$udid" -b >/dev/null
    sleep 45
    safari X=1
    suite asyncify
    ;;
esac
