#!/usr/bin/env bash
# Fails when the archive about to be published is not the one the release
# accepted.
#
# Usage: bash tool/ci/release_check_archive.sh <archive> <accepted sha256>
set -euo pipefail

archive="${1:?usage: release_check_archive.sh <archive> <accepted sha256>}"
accepted="${2:?usage: release_check_archive.sh <archive> <accepted sha256>}"

got=$(shasum -a 256 < "$archive" | cut -d' ' -f1)
if [ "$got" != "$accepted" ]; then
  echo "::error::this archive's sha256 $got is not the accepted $accepted" >&2
  exit 1
fi
