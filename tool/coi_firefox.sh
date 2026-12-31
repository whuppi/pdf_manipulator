#!/usr/bin/env bash
# The browser program of the `firefox-coi` test platform (dart_test.yaml):
# Firefox behind tool/coi_browser.dart. COI_BROWSER names the Firefox.
export COI_BROWSER="${COI_BROWSER:-/Applications/Firefox.app/Contents/MacOS/firefox}"
exec dart --packages="$(dirname "$0")/../.dart_tool/package_config.json" "$(dirname "$0")/coi_browser.dart" "$@"
