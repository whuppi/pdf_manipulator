#!/usr/bin/env bash
# One job: the plain app on this emulator. PASS: 100 frames drawn, the test
# ends, and a screenshot is taken while the app is up (read by eye).
# Exit: 0 pass, 10 hung, 20 never reached the test, 30 the test failed.
set -u
flutter="fvm flutter"
sdk="${ANDROID_HOME:-$ANDROID_SDK_ROOT}"
adb="$(command -v adb || echo "$sdk/platform-tools/adb")"
repo="$PWD"
out="$repo/probe-out"
mkdir -p "$out"

say() { echo "PROBE-RUN $*" | tee -a "$out/verdict.txt"; }
limited() { perl -e 'alarm shift; exec @ARGV' "$@"; }
shot() {
  mkdir -p "$out/$1-console"
  limited 60 "$adb" exec-out screencap -p >"$out/$1-screencap.png" 2>"$out/$1-screencap.err"
  limited 60 "$adb" emu screenrecord screenshot "$out/$1-console" >"$out/$1-console.log" 2>&1
  say "$1 screenshot: screencap $(wc -c <"$out/$1-screencap.png" | tr -d ' ') bytes, console $(cat "$out/$1-console"/*.png 2>/dev/null | wc -c | tr -d ' ') bytes"
}

say "job ${PROBE_JOB:-?}"
say "emulator: $("$sdk/emulator/emulator" -version 2>/dev/null | head -1)"
cp "${ANDROID_EMULATOR_TMP:-/tmp}/emulator-stdout.log" "$out/" 2>/dev/null
grep -iE 'gles_mode_selected|vulkan_mode_selected|Selecting Vulkan device|OpenGL Vendor|OpenGL Renderer|GPU #1|unsupported|not support' "$out/emulator-stdout.log" 2>/dev/null | head -10 | while read -r line; do say "boot log: $line"; done
say "image: $(limited 30 "$adb" shell getprop ro.build.fingerprint | tr -d '\r') API $(limited 30 "$adb" shell getprop ro.build.version.sdk | tr -d '\r')"
say "surfaceflinger: $(limited 60 "$adb" shell dumpsys SurfaceFlinger 2>/dev/null | grep -m1 'GLES' | cut -c1-200)"
limited 30 "$adb" shell input keyevent KEYCODE_HOME
shot home

work="${RUNNER_TEMP:?}/plain"
mkdir -p "$work" && cp .fvmrc "$work/"
(cd "$work" && $flutter create --platforms=android probeplain) >"$out/create.log" 2>&1
dir="$work/probeplain"
pkg=com.example.probeplain
cp .fvmrc "$dir/"
mkdir -p "$dir/integration_test"
cp probe4/plain_test.dart probe4/probe_beat.dart "$dir/integration_test/"
(cd "$dir" && $flutter pub add 'dev:integration_test:{"sdk":"flutter"}') >>"$out/create.log" 2>&1
say "the pubspec names pdf_manipulator $(grep -c pdf_manipulator "$dir/pubspec.yaml") times"
manifest="$dir/android/app/src/main/AndroidManifest.xml"
if [ "${PROBE_IMPELLER:-on}" = off ]; then
  perl -pi -e 's|</application>|    <meta-data android:name="io.flutter.embedding.android.EnableImpeller" android:value="false" />\n    </application>|' "$manifest"
fi
say "EnableImpeller lines in the manifest: $(grep -c EnableImpeller "$manifest")"

"$adb" logcat -c >/dev/null 2>&1
"$adb" logcat -v time >"$out/logcat.txt" 2>&1 &
logcat=$!
(cd "$dir" && exec perl -e 'setpgrp; exec @ARGV or die "exec $ARGV[0]: $!\n"' $flutter test integration_test/plain_test.dart) >"$out/run.log" 2>&1 &
pid=$!
t0=$SECONDS
since=''
pictured=''
hung=''
while kill -0 "$pid" 2>/dev/null; do
  sleep 3
  if [ -z "$pictured" ] && grep -q 'PROBE HUNDRED' "$out/logcat.txt"; then
    pictured=1
    shot app
  fi
  if grep -q 'PROBE control BEGIN' "$out/logcat.txt"; then
    [ -n "$since" ] || since=$SECONDS
    if ! grep -q 'PROBE control END' "$out/logcat.txt" && [ $((SECONDS - since)) -gt 180 ]; then
      hung=1
      break
    fi
  elif [ $((SECONDS - t0)) -gt 1500 ]; then
    break
  fi
done
if [ -n "$hung" ]; then shot stuck; fi
kill -KILL -- "-$pid" 2>/dev/null
kill "$logcat" 2>/dev/null

say "renderer: $(grep -ioE 'Using the Impeller rendering backend[^.]*|Using the Skia[^.]*' "$out/logcat.txt" | head -2 | tr '\n' ' ')(empty means no Impeller line)"
say "first frame: $(grep -m1 -o 'PROBE FIRST FRAME [0-9]* ms after BEGIN' "$out/logcat.txt")"
say "hundred: $(grep -m1 'PROBE HUNDRED' "$out/logcat.txt" | cut -c1-200)"
say "last status: $(grep 'PROBE ' "$out/logcat.txt" | tail -1 | cut -c1-200)"
tail -4 "$out/run.log" | cut -c1-200
if grep -q 'PROBE control END' "$out/logcat.txt" && grep -q 'PROBE HUNDRED' "$out/logcat.txt"; then
  say "VERDICT PASS (the picture of the app is read by eye)"
  exit 0
elif [ -n "$hung" ]; then
  say "VERDICT HUNG"
  exit 10
elif grep -q 'PROBE control BEGIN' "$out/logcat.txt"; then
  say "VERDICT TEST FAILED"
  exit 30
fi
say "VERDICT NEVER REACHED THE TEST"
exit 20
