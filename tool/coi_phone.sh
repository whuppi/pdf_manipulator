#!/usr/bin/env bash
# The browser program of the `iphone-safari-coi` test platform
# (dart_test.yaml): tool/phone_open.sh, which runs whuppi/ci's
# phone_browser.sh, found on PATH, behind tool/coi_browser.dart.
export COI_BROWSER=phone_open.sh
exec dart --packages="$(dirname "$0")/../.dart_tool/package_config.json" "$(dirname "$0")/coi_browser.dart" "$@"
