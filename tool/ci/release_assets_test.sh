#!/usr/bin/env bash
# Tests release_flatten.sh and release_check_assets.sh on a throwaway tree shaped
# like the downloaded compile artifacts. Run by `make test-guards`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }

a="$dir/artifacts"
put() { mkdir -p "$(dirname "$a/$1")"; echo x > "$a/$1"; }
for t in arm arm64 x64 x86; do put "bin-android/android-$t/libpdf_manipulator_engine.so"; done
put bin-ios/ios-arm64/libpdf_manipulator_engine.dylib
put bin-ios/ios-sim-arm64/libpdf_manipulator_engine.dylib
put bin-ios/ios-sim-x64/libpdf_manipulator_engine.dylib
for t in arm64 x64; do
  put "bin-linux/linux-$t/libpdf_manipulator_engine.so"
  put "bin-macos/macos-$t/libpdf_manipulator_engine.dylib"
  put "bin-windows/windows-$t/pdf_manipulator_engine.dll"
done
for f in pdf_manipulator_engine.js pdf_manipulator_engine_manifest.json pdf_manipulator_engine_bg.0.wasm pdf_manipulator_engine_bg.1.wasm pdf_manipulator_engine_asyncify_bg.0.wasm pdf_manipulator_engine_asyncify_bg.1.wasm; do
  put "bin-wasm/wasm/$f"
done
for family in Mono Sans Serif; do
  for style in Bold BoldItalic Italic Regular; do
    put "bin-wasm/wasm/Liberation$family-$style.face"
  done
done
put "bin-wasm/wasm/PdfManipulatorDingbats-Regular.face"

mkdir -p "$dir/web_assets"
echo js > "$dir/web_assets/executor_worker.js"
(cd "$dir" && bash "$here/release_flatten.sh" "$a" "$dir/release" > /dev/null)
[ -f "$dir/release/ios-sim-x64-libpdf_manipulator_engine.dylib" ] && [ -f "$dir/release/wasm-pdf_manipulator_engine.js" ] && [ -f "$dir/release/wasm-executor_worker.js" ] || fail "flattened names"

if bash "$here/release_check_assets.sh" "$dir/release" > "$dir/out" 2>&1; then
  fail "it passed without NOTICES.txt"
fi
grep -q "Missing binaries: NOTICES.txt" "$dir/out" || fail "it does not name what is missing: $(cat "$dir/out")"

echo notices > "$dir/release/NOTICES.txt"
# A stand-in for readelf: each fake library holds the versions it needs.
printf '#!/usr/bin/env bash\ncat "$2"\n' > "$dir/readelf"
chmod +x "$dir/readelf"
export READELF="$dir/readelf"
floor=$(sed -nE 's/^[|] Linux [|].*glibc ([0-9]+\.[0-9]+)\+.*/\1/p' "$here/../../README.md")
for t in arm64 x64; do
  printf 'Name: GLIBC_2.17\nName: GLIBC_%s\n' "$floor" > "$dir/release/linux-$t-libpdf_manipulator_engine.so"
done
bash "$here/release_check_assets.sh" "$dir/release" > "$dir/out" 2>&1 || fail "a complete folder failed: $(cat "$dir/out")"
grep -q "All 34 binaries present" "$dir/out" || fail "count: $(cat "$dir/out")"

printf 'Name: GLIBC_2.99\nName: GLIBC_2.9\n' > "$dir/release/linux-x64-libpdf_manipulator_engine.so"
if bash "$here/release_check_assets.sh" "$dir/release" > "$dir/out" 2>&1; then
  fail "it passed a library that needs a newer glibc than the README states"
fi
grep -q "needs glibc 2.99, above the $floor" "$dir/out" || fail "it does not say why: $(cat "$dir/out")"
refuses() {
  printf 'Name: GLIBC_%s\nName: %s\n' "$floor" "$1" > "$dir/release/linux-x64-libpdf_manipulator_engine.so"
  if bash "$here/release_check_assets.sh" "$dir/release" > "$dir/out" 2>&1; then
    fail "it passed a library that needs $1"
  fi
  grep -q "needs $2" "$dir/out" || fail "it does not say why: $(cat "$dir/out")"
}
refuses GCC_12.0.0 "GCC 12.0.0"
refuses GLIBCXX_3.4.30 "GLIBCXX 3.4.30"
refuses GLIBC_ABI_DT_RELR GLIBC_ABI_DT_RELR
printf 'Name: GLIBC_%s\nName: GCC_4.2.0\nName: GLIBCXX_3.4.25\n' "$floor" > "$dir/release/linux-x64-libpdf_manipulator_engine.so"
bash "$here/release_check_assets.sh" "$dir/release" > "$dir/out" 2>&1 || fail "it refused versions every $floor system has: $(cat "$dir/out")"
printf 'Name: GLIBC_%s\n' "$floor" > "$dir/release/linux-x64-libpdf_manipulator_engine.so"

echo stray > "$dir/release/linux-x64-libpdf_manipulator_engine.a"
if bash "$here/release_check_assets.sh" "$dir/release" > "$dir/out" 2>&1; then
  fail "it uploaded a file nothing asks for"
fi
grep -q "Files no release asset names: linux-x64-libpdf_manipulator_engine.a" "$dir/out" || fail "it does not name the stray file: $(cat "$dir/out")"
echo "release_assets_test: ok"
