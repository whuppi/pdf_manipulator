#!/usr/bin/env bash
# Test teardown wall: a document, editor or builder a test opens into a variable is disposed by
# addTearDown, so a failing assertion cannot leave it open for the tests after it. The logic, the
# codemod that fixes a failure and what the wall does not see are in tool/test_teardown.dart.
set -euo pipefail

cd "$(dirname "$0")/.."

: "${DART:=dart}"
# Unquoted: the variable may hold two words, `fvm dart`.
exec $DART run tool/test_teardown.dart check test
