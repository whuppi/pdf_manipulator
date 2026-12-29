#!/usr/bin/env bash
# The row's own command, watched. Where the first UI test never ends, each of
# the five is then run alone.
set -u
: >probe-run.log
# A time limit that ends the command with everything it started.
limit() {
  perl -e 'my $t = shift; my $p = fork; if (!$p) { setpgrp; exec @ARGV } $SIG{ALRM} = sub { kill "KILL", -$p }; alarm $t; waitpid $p, 0' "$@"
}
adb="$(command -v adb || echo "${ANDROID_HOME:-$ANDROID_SDK_ROOT}/platform-tools/adb")"
"$adb" logcat -v time >logcat-full.txt 2>&1 &
full=$!
bash probe/watch.sh >probe-device.log 2>&1 &
watch=$!
limit 3000 "${MAKE:-make}" test-example-android 2>&1 | tee -a probe-run.log
if ! grep -q 'the chip is there' probe-run.log; then
  echo "=== the first UI test did not end: each UI test alone" | tee -a probe-run.log
  cd example || exit 1
  for name in 'cancel-before-start' 'parallel-opens' 'instant-dispose' 'tab navigation'; do
    echo "=== alone: $name" | tee -a ../probe-run.log
    limit 420 "${FLUTTER:-flutter}" test --timeout=5m \
      --plain-name "$name" integration_test/pdf_smoke_test.dart 2>&1 | tail -15 | tee -a ../probe-run.log
  done
  cd ..
fi
kill "$watch" "$full" 2>/dev/null || true
grep -E 'PROBE UI' probe-run.log | grep -vE 'frame [0-9]+ drawn' | tail -40
exit 0
