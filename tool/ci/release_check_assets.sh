#!/usr/bin/env bash
# release_check_assets.sh <release dir> — fails, naming each, when an asset a
# release ships is missing from the folder, or the folder holds a file no user's
# build hook or setup command asks for. test/hook/release_assets_test.dart holds
# the list below to what they ask for.
#
#   bash tool/ci/release_check_assets.sh release
set -euo pipefail

release="${1:?usage: release_check_assets.sh <release dir>}"

# The guards read this list: one asset a line.
expected=(
  android-arm-libpdf_manipulator_engine.so
  android-arm64-libpdf_manipulator_engine.so
  android-x64-libpdf_manipulator_engine.so
  android-x86-libpdf_manipulator_engine.so
  ios-arm64-libpdf_manipulator_engine.dylib
  ios-sim-arm64-libpdf_manipulator_engine.dylib
  ios-sim-x64-libpdf_manipulator_engine.dylib
  linux-arm64-libpdf_manipulator_engine.so
  linux-x64-libpdf_manipulator_engine.so
  macos-arm64-libpdf_manipulator_engine.dylib
  macos-x64-libpdf_manipulator_engine.dylib
  windows-arm64-pdf_manipulator_engine.dll
  windows-x64-pdf_manipulator_engine.dll
  wasm-pdf_manipulator_engine.js
  wasm-pdf_manipulator_engine_manifest.json
  wasm-pdf_manipulator_engine_bg.0.wasm
  wasm-pdf_manipulator_engine_bg.1.wasm
  wasm-pdf_manipulator_engine_asyncify_bg.0.wasm
  wasm-pdf_manipulator_engine_asyncify_bg.1.wasm
  wasm-executor_worker.js
  wasm-LiberationMono-Bold.face
  wasm-LiberationMono-BoldItalic.face
  wasm-LiberationMono-Italic.face
  wasm-LiberationMono-Regular.face
  wasm-LiberationSans-Bold.face
  wasm-LiberationSans-BoldItalic.face
  wasm-LiberationSans-Italic.face
  wasm-LiberationSans-Regular.face
  wasm-LiberationSerif-Bold.face
  wasm-LiberationSerif-BoldItalic.face
  wasm-LiberationSerif-Italic.face
  wasm-LiberationSerif-Regular.face
  wasm-PdfManipulatorDingbats-Regular.face
  NOTICES.txt
)
missing=()
for f in "${expected[@]}"; do
  [ -f "$release/$f" ] || missing+=("$f")
done
if [ "${#missing[@]}" -gt 0 ]; then
  echo "::error::Missing binaries: ${missing[*]}" >&2
  exit 1
fi
extra=()
for f in "$release"/*; do
  name=$(basename "$f")
  case " ${expected[*]} " in
    *" $name "*) ;;
    *) extra+=("$name") ;;
  esac
done
if [ "${#extra[@]}" -gt 0 ]; then
  echo "::error::Files no release asset names: ${extra[*]}" >&2
  exit 1
fi
echo "All ${#expected[@]} binaries present"
bash "$(dirname "$0")/release_check_glibc.sh" "$release"
