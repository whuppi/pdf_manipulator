#!/usr/bin/env bash
# The browser program of the `safari-coi` test platform (dart_test.yaml):
# safaridriver behind tool/coi_browser.dart, so Safari opens the test page
# through the proxy that adds COOP and COEP.
export COI_BROWSER="${COI_BROWSER:-/usr/bin/safaridriver}"
exec dart --packages="$(dirname "$0")/../.dart_tool/package_config.json" "$(dirname "$0")/coi_browser.dart" "$@"
