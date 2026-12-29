#!/usr/bin/env bash
# One test on a fresh emulator: plain (an app without the package), alone (the
# example's first UI test), noimpeller (the same with Impeller off).
# Exit: 0 drew, 10 hung, 20 never reached the test, 30 the test failed.
set -u
mode="$1"
flutter="${FLUTTER:-fvm flutter}"
sdk="${ANDROID_HOME:-$ANDROID_SDK_ROOT}"
adb="$(command -v adb || echo "$sdk/platform-tools/adb")"
repo="$PWD"
out="$repo/probe-out"
mkdir -p "$out"

say() { echo "PROBE-RUN $*" | tee -a "$out/verdict.txt"; }
limited() { perl -e 'alarm shift; exec @ARGV' "$@"; }

shot() { # <name>: the phone's own screenshot and the emulator console's
  mkdir -p "$out/$1-console"
  limited 60 "$adb" exec-out screencap -p >"$out/$1-screencap.png" 2>"$out/$1-screencap.err"
  limited 60 "$adb" emu screenrecord screenshot "$out/$1-console" >"$out/$1-console.log" 2>&1
  say "$1 screenshot: screencap $(wc -c <"$out/$1-screencap.png" | tr -d ' ') bytes, console $(cat "$out/$1-console"/*.png 2>/dev/null | wc -c | tr -d ' ') bytes"
}

# ── What the emulator says it is ──
say "mode $mode"
say "emulator: $("$sdk/emulator/emulator" -version 2>/dev/null | head -1)"
cp "${ANDROID_EMULATOR_TMP:-/tmp}/emulator-stdout.log" "$out/" 2>/dev/null
grep -iE 'gpu|swiftshader|renderer|opengl|vulkan' "$out/emulator-stdout.log" 2>/dev/null | head -15 | while read -r line; do say "boot log: $line"; done
limited 30 "$adb" shell getprop | grep -iE 'egl|opengles|vulkan|gltransport|ro.build.fingerprint' | while read -r line; do say "prop: $line"; done
say "surfaceflinger: $(limited 60 "$adb" shell dumpsys SurfaceFlinger 2>/dev/null | grep -m1 'GLES')"

limited 30 "$adb" shell input keyevent KEYCODE_HOME
limited 30 "$adb" shell 'dumpsys window | grep -m1 mCurrentFocus' | while read -r line; do say "home: $line"; done
shot home

# ── The project of this run ──
if [ "$mode" = plain ]; then
  work="${RUNNER_TEMP:?}/plain"
  mkdir -p "$work" && cp .fvmrc "$work/"
  (cd "$work" && $flutter create --platforms=android probeplain) >"$out/create.log" 2>&1
  dir="$work/probeplain"
  cp .fvmrc "$dir/"
  mkdir -p "$dir/integration_test"
  cp probe3/plain_test.dart "$dir/integration_test/plain_test.dart"
  cp example/integration_test/probe_beat.dart "$dir/integration_test/"
  (cd "$dir" && $flutter pub add 'dev:integration_test:{"sdk":"flutter"}') >>"$out/create.log" 2>&1
  pkg=com.example.probeplain
  test=(integration_test/plain_test.dart)
  say "the plain app's pubspec names pdf_manipulator $(grep -c pdf_manipulator "$dir/pubspec.yaml") times"
else
  dir="$repo/example"
  pkg=com.example.pdf_manipulator_example
  test=(--plain-name 'app boots and detects' integration_test/pdf_smoke_test.dart)
  manifest="$dir/android/app/src/main/AndroidManifest.xml"
  if [ "$mode" = noimpeller ]; then
    perl -pi -e 's|</application>|    <meta-data android:name="io.flutter.embedding.android.EnableImpeller" android:value="false" />\n    </application>|' "$manifest"
  fi
  say "EnableImpeller lines in the manifest: $(grep -c EnableImpeller "$manifest")"
fi

dumps() {
  local pid
  pid="$(limited 30 "$adb" shell pidof -s "$pkg" | tr -d '\r')"
  if [ -z "$pid" ]; then
    say "no process of $pkg to dump"
    shot stuck
    return
  fi
  say "dumping pid=$pid name=$(limited 30 "$adb" shell cat "/proc/$pid/cmdline" | tr '\0' ' ')"
  limited 60 "$adb" shell top -H -b -n 1 -p "$pid" >"$out/threads.txt" 2>&1
  grep -E '1\.raster|1\.ui|1\.io|[0-9]+ +[a-z0-9_]+ ' "$out/threads.txt" | head -14 | while read -r line; do say "thread: $line"; done
  shot stuck
  limited 30 "$adb" root >"$out/root.txt" 2>&1
  limited 60 "$adb" wait-for-device
  limited 200 "$adb" shell debuggerd -b "$pid" >"$out/stacks.txt" 2>&1
  say "stacks: $(wc -l <"$out/stacks.txt" | tr -d ' ') lines, $(grep -m1 'Cmd line' "$out/stacks.txt")"
}

# ── The run ──
"$adb" logcat -c >/dev/null 2>&1
"$adb" logcat -v time >"$out/logcat.txt" 2>&1 &
logcat=$!
(cd "$dir" && exec perl -e 'setpgrp; exec @ARGV or die "exec $ARGV[0]: $!\n"' $flutter test "${test[@]}") >"$out/run.log" 2>&1 &
pid=$!
t0=$SECONDS
since=''
verdict=''
while kill -0 "$pid" 2>/dev/null; do
  sleep 5
  if grep -q 'PROBE [a-z]* BEGIN' "$out/logcat.txt"; then
    [ -n "$since" ] || since=$SECONDS
    grep -q 'PROBE [a-z]* END' "$out/logcat.txt" && continue
    if [ $((SECONDS - since)) -gt 240 ]; then
      verdict=HUNG
      break
    fi
  elif [ $((SECONDS - t0)) -gt 2400 ]; then
    break
  fi
done
if [ -z "$verdict" ]; then
  if grep -q 'PROBE [a-z]* END' "$out/logcat.txt"; then
    verdict=DREW
  elif grep -q 'PROBE [a-z]* BEGIN' "$out/logcat.txt"; then
    verdict=FAILED
  else
    verdict=NEVER
  fi
fi

if [ "$verdict" = HUNG ]; then dumps; else shot end; fi
kill -KILL -- "-$pid" 2>/dev/null
kill "$logcat" 2>/dev/null

say "renderer: $(grep -ioE 'Using the Impeller rendering backend[^.]*|[^ ]*impeller[^)]{0,80}opt[^)]{0,80}|Using the Skia[^.]*' "$out/logcat.txt" | head -2 | tr '\n' ' ')(empty means no renderer line)"
say "Android drew the window: $(grep -m1 "Displayed $pkg" "$out/logcat.txt" | cut -c1-160)"
say "first frame: $(grep -m1 -o 'PROBE FIRST FRAME [0-9]* ms after BEGIN' "$out/logcat.txt")"
say "last status: $(grep 'PROBE ' "$out/logcat.txt" | tail -1 | cut -c1-200)"
tail -5 "$out/run.log" | cut -c1-200
case "$verdict" in
  DREW) say "VERDICT DREW"; exit 0 ;;
  HUNG) say "VERDICT HUNG: the test began and did not end in 240 s"; exit 10 ;;
  FAILED) say "VERDICT TEST FAILED (it began, ended without drawing its end line)"; exit 30 ;;
  *) say "VERDICT NEVER REACHED THE TEST"; exit 20 ;;
esac
