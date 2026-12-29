#!/usr/bin/env bash
# Every 10 s once the first UI test has begun: a screenshot, the frames the app
# has drawn, the busiest processes of the phone and of the machine.
set -u
adb="$(command -v adb || echo "${ANDROID_HOME:-$ANDROID_SDK_ROOT}/platform-tools/adb")"
limited() { perl -e 'alarm shift; exec @ARGV' "$@" 2>/dev/null; }
until grep -q 'PROBE UI' probe-run.log 2>/dev/null; do sleep 3; done
pkg="$(limited 20 "$adb" shell pm list packages | sed -n 's/^package://p' | grep -i pdf | head -1 | tr -d '\r')"
echo "package: $pkg"
mkdir -p shots
n=0
while [ "$n" -lt 180 ]; do
  n=$((n + 1))
  echo "=== $(date -u +%H:%M:%S) look $n"
  limited 20 "$adb" exec-out screencap -p >"shots/$(printf %03d "$n").png" || echo "screencap: no answer"
  limited 20 "$adb" shell dumpsys gfxinfo "$pkg" | grep -E 'Total frames|Janky|50th|90th|99th|Pipeline|^Uptime' || echo "gfxinfo: no answer"
  echo "-- phone"
  limited 20 "$adb" shell top -b -n 1 -m 6 -o PID,%CPU,NAME | tail -7
  echo "-- machine"
  ps -Ao pcpu=,rss=,comm= | sort -rn | head -5
  sysctl -n vm.loadavg
  # The dumps are kept small: a screenshot a look, the last 180 looks.
  grep -q 'the chip is there' probe-run.log && [ "$n" -gt 6 ] && break
  sleep 10
done
