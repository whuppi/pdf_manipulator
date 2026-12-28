#!/usr/bin/env bash
# Round after round on one phone, each in a browser started afresh: the page
# warms the engine as the suite does, then saves the large document to a slow
# sink, a new worker each time.
#
# $1 is the tier: `asis`, or `noomg`, which starts the browser with
# JavaScriptCore's optimising WebAssembly compiler off.
set -u
tier="$1"
began=$SECONDS
round=0
# No round starts after 45 minutes: one takes 9 at the worst, and the row has 60.
while [ $((SECONDS - began)) -lt 2700 ]; do
  round=$((round + 1))
  xcrun simctl terminate booted com.apple.mobilesafari >/dev/null 2>&1 || true
  sleep 5
  if [ "$tier" = noomg ]; then
    env SIMCTL_CHILD___XPC_JSC_useOMGJIT=0 SIMCTL_CHILD_JSC_useOMGJIT=0 \
      xcrun simctl launch booted com.apple.mobilesafari >/dev/null || echo "launch failed"
  else
    xcrun simctl launch booted com.apple.mobilesafari >/dev/null || echo "launch failed"
  fi
  sleep 5
  echo "=== ROUND $round $tier" >>probe-run.log
  "${MAKE:-make}" -o web_assets/pdf_manipulator_engine_bg.0.wasm test-ops-opfs \
    TEST_ARGS="-r expanded -n 'engine.init|probe:'" 2>&1 | tee round.log >>probe-run.log
  status=${PIPESTATUS[0]}
  echo "round $round $tier exit $status after $((SECONDS - began)) s"
  grep -E 'PROBE (PAGE|WARM|TRAP|STUCK|ROUND)|Some tests failed' round.log | cut -c1-900
  grep -E 'PROBE save ' round.log | tail -3
done
