#!/usr/bin/env bash
# Codec dependency wall: the API accepts PNG and JPEG images only, so no crate
# that decodes another image format may be part of a shipped engine. The
# `image` crate links every codec its features name into any build that
# sniffs a format, so a feature added "for later" is bytes in every render
# engine.
#
# For each feature string of build.json (native, wasm) it asks cargo whether a
# banned crate is in the engine's dependency graph for that feature set. The
# lockfile is no proof: it lists the crates of features we do not ship (the
# `barcodes` feature pulls qrcode, which enables every codec of `image`).
set -euo pipefail

cd "$(dirname "$0")/.."

banned="tiff"
manifest=vendor/pdf_oxide/Cargo.toml
status=0

features_of() {
  python3 -I -c 'import json,sys; print(json.load(open("build.json"))["features"][sys.argv[1]])' "$1"
}

for kind in native wasm; do
  features=$(features_of "$kind")
  triple=$(rustc -vV | sed -n 's/^host: //p')
  [ "$kind" = wasm ] && triple=wasm32-unknown-unknown
  for crate in $banned; do
    if out=$(cargo tree --locked --manifest-path "$manifest" --no-default-features \
        --features "$features" --target "$triple" -e normal -i "$crate" 2>&1); then
      echo "check_codec_deps: the $kind engine ($features) depends on '$crate', an image codec the API never accepts:"
      sed -n 1,12p <<<"$out"
      status=1
    elif ! grep -q "did not match any packages" <<<"$out"; then
      echo "check_codec_deps: cargo tree failed for the $kind engine:"
      tail -n 12 <<<"$out"
      status=1
    fi
  done
done
exit "$status"
