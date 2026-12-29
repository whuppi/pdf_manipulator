#!/usr/bin/env bash
# The row's own command, then three controls. Each run is watched: where a test
# section says BEGIN and no END follows for 4 minutes, the phone is dumped and
# the run is ended.
set -u
flutter="${FLUTTER:-fvm flutter}"
adb="$(command -v adb || echo "${ANDROID_HOME:-$ANDROID_SDK_ROOT}/platform-tools/adb")"
out="$PWD/probe-out"
mkdir -p "$out"

limited() { perl -e 'alarm shift; exec @ARGV' "$@" 2>&1; }

dumps() {
  local d="$out/dump-$1" pid
  mkdir -p "$d"
  limited 30 "$adb" exec-out screencap -p >"$d/screen.png"
  limited 30 "$adb" shell 'ps -A | grep -i example' >"$d/ps.txt"
  pid="$(awk '{print $2}' "$d/ps.txt" | head -1)"
  limited 30 "$adb" shell dumpsys window | grep -E 'mCurrentFocus|mFocusedApp|mAwake|mScreenOn' >"$d/focus.txt"
  limited 30 "$adb" shell dumpsys activity activities | grep -E 'ResumedActivity|mResumed|state=' >"$d/activity.txt"
  limited 30 "$adb" shell dumpsys power | grep -E 'mWakefulness|Display Power' >>"$d/focus.txt"
  limited 60 "$adb" shell top -b -n 1 -H -m 25 >"$d/top-threads.txt"
  ps -Ao pcpu=,rss=,comm= | sort -rn | head -8 >"$d/machine.txt"
  sysctl -n vm.loadavg >>"$d/machine.txt"
  # Last: becoming root restarts the phone's side of adb.
  limited 30 "$adb" root >"$d/root.txt"
  limited 30 "$adb" wait-for-device
  [ -n "$pid" ] && limited 120 "$adb" shell debuggerd -b "$pid" >"$d/stacks.txt"
}

run() {
  local tag="$1" dir="$2" pid cat since='' seen=0 t0=$SECONDS begun ended
  shift 2
  echo "=== run $tag" | tee -a probe-run.log
  "$adb" shell am force-stop com.example.pdf_manipulator_example >/dev/null 2>&1
  "$adb" logcat -c >/dev/null 2>&1
  "$adb" logcat -v time >"$out/logcat-$tag.txt" 2>&1 &
  cat=$!
  (cd "$dir" && exec perl -e 'setpgrp; exec @ARGV or die "exec $ARGV[0]: $!\n"' "$@") >"$out/run-$tag.log" 2>&1 &
  pid=$!
  while kill -0 "$pid" 2>/dev/null; do
    sleep 5
    begun=$(grep -c 'PROBE [a-z]* BEGIN' "$out/logcat-$tag.txt")
    ended=$(grep -c 'PROBE [a-z]* END' "$out/logcat-$tag.txt")
    if [ "$begun" -le "$ended" ]; then
      since=''
    elif [ -z "$since" ] || [ "$begun" != "$seen" ]; then
      since=$SECONDS seen=$begun
    fi
    if { [ -n "$since" ] && [ $((SECONDS - since)) -gt 240 ]; } || [ $((SECONDS - t0)) -gt 3000 ]; then
      echo "stuck or too long after $((SECONDS - t0)) s: dumping" | tee -a probe-run.log
      dumps "$tag"
      kill -KILL -- "-$pid" 2>/dev/null
      break
    fi
  done
  wait "$pid"
  echo "run $tag ended $? after $((SECONDS - t0)) s" | tee -a probe-run.log
  kill "$cat" 2>/dev/null
  grep 'PROBE' "$out/logcat-$tag.txt" | cut -c1-200 | grep -v ' pump [1-9]' | head -60 | tee -a probe-run.log
  grep -E '✅|❌|🎉|Some tests|All tests|^exec ' "$out/run-$tag.log" | tail -8 | tee -a probe-run.log
}

run suite . "${MAKE:-make}" test-example-android

$flutter create --platforms=android probeplain >"$out/create.log" 2>&1
mkdir -p probeplain/integration_test
cp probe/plain_test.dart example/integration_test/probe_beat.dart probeplain/integration_test/
(cd probeplain && $flutter pub add 'dev:integration_test:{"sdk":"flutter"}') >>"$out/create.log" 2>&1
run plain probeplain $flutter test integration_test/plain_test.dart

run alone example $flutter test --plain-name 'app boots and detects' integration_test/pdf_smoke_test.dart

manifest=example/android/app/src/main/AndroidManifest.xml
perl -pi -e 's|</application>|  <meta-data android:name="io.flutter.embedding.android.EnableImpeller" android:value="false" />\n    </application>|' "$manifest"
grep -c EnableImpeller "$manifest" | tee -a probe-run.log
run noimpeller example $flutter test --plain-name 'app boots and detects' integration_test/pdf_smoke_test.dart
exit 0
