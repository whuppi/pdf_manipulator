#!/usr/bin/env bash
# Device-font wall: the engine draws and embeds with the fonts of its instance's
# `PdfConfig.fonts` and nothing the machine has, so a page renders the same on
# every machine. No source of the fork that a shipped operation reaches may
# walk the machine's font directories or read a font file by a fixed path.
#
# The files of the fork's own library surface that no host operation calls
# (`writer/font_discovery.rs`, the public `SystemFontDb`) are listed below with
# the reason; a call to it from the host layer, the renderer, the converters or
# the office writer fails here.
set -euo pipefail

cd "$(dirname "$0")/.."

src=vendor/pdf_oxide/src
status=0

# What reads the machine's fonts: a fontdb scan, or a fixed font path.
pattern='load_system_fonts|load_fonts_dir|load_font_file|/usr/share/fonts|/Library/Fonts|/System/Library/Fonts|C:\\Windows\\Fonts|AppData/Local/Microsoft/Windows/Fonts'

# Files outside the shipped path, each with its reason.
allowed=(
  "writer/font_discovery.rs"   # the public SystemFontDb of the library; no host op, renderer or converter calls it
  "fonts/truetype_parser.rs"   # a font fixture lookup of upstream's tests, under cfg(test)
)

while IFS= read -r hit; do
  file=${hit%%:*}
  rel=${file#"$src"/}
  skip=0
  for ok in "${allowed[@]}"; do
    [ "$rel" = "${ok%% *}" ] && skip=1
  done
  [ "$skip" = 1 ] && continue
  echo "check_device_fonts: $hit"
  status=1
done < <(grep -rnE "$pattern" "$src" --include='*.rs' | grep -vE '^[^:]+:[0-9]+:\s*//' || true)

# A caller of the allowed file from the shipped path.
if grep -rnE 'SystemFontDb|font_discovery' "$src/host" "$src/rendering" "$src/compliance" "$src/converters" "$src/fonts" --include='*.rs' >/dev/null 2>&1; then
  grep -rnE 'SystemFontDb|font_discovery' "$src/host" "$src/rendering" "$src/compliance" "$src/converters" "$src/fonts" --include='*.rs' | sed 's/^/check_device_fonts: /'
  status=1
fi

if [ "$status" = 0 ]; then
  echo "check_device_fonts: clean"
fi
exit "$status"
