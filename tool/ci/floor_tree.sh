#!/usr/bin/env bash
# floor_tree.sh — turns a checkout into the package the oldest supported SDK
# can resolve, in place: .fvmrc names FLUTTER_FLOOR_VERSION of
# tool/versions.env, pubspec.yaml loses the dev dependencies the floor check
# does not use (tool/floor_pubspec.sh), and the example packages go, since
# their UI package needs a newer Dart than the floor.
#
# It rewrites the files it names, so it runs only on a CI checkout.
#
#   CI=true bash tool/ci/floor_tree.sh   (from the package root)
set -euo pipefail

if [ -z "${CI:-}" ]; then
  echo "floor_tree: refused: it rewrites .fvmrc and pubspec.yaml and deletes the examples, so it runs only on CI (CI is not set)" >&2
  exit 1
fi

source tool/versions.env
[ -n "${FLUTTER_FLOOR_VERSION:-}" ] || { echo "floor_tree: tool/versions.env sets no FLUTTER_FLOOR_VERSION" >&2; exit 1; }

printf '{\n  "flutter": "%s"\n}\n' "$FLUTTER_FLOOR_VERSION" > .fvmrc
bash tool/floor_pubspec.sh < pubspec.yaml > pubspec.floor
mv pubspec.floor pubspec.yaml
rm -rf example example_trimmed
