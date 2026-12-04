#!/usr/bin/env bash
# Installs pypdfium2, the PDFium witness of the render section, for
# `make test-audit`. It bundles PDFium's binaries and is never linked into the
# package. Needs python3 with venv.
# The pin is a pip pin (tool/versions.env), which pip checks against PyPI's own
# metadata; no sha is tracked.
# Usage:  bash tool/audit/install_pdfium.sh
# Result: ${PDFIUM_HOME:-<repo>/target/pdfium}/<version>/bin/python
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
# shellcheck source=/dev/null  # runtime path; not followed at lint time
. "$ROOT/tool/versions.env"

DEST="${PDFIUM_HOME:-$ROOT/target/pdfium}/$PYPDFIUM2_VERSION"
if [[ ! -x "$DEST/bin/python" ]]; then
  # Debian and Ubuntu ship venv in a package of its own; macOS python has it.
  if [[ "$(uname -s)" != "Darwin" ]] && ! python3 -c 'import venv, ensurepip' >/dev/null 2>&1; then
    sudo apt-get install -y --no-install-recommends python3-venv
  fi
  python3 -m venv "$DEST"
  "$DEST/bin/python" -m pip install --quiet "pypdfium2==$PYPDFIUM2_VERSION"
fi

"$DEST/bin/python" -c \
  'import pypdfium2; print("pypdfium2", pypdfium2.version.PYPDFIUM_INFO)'
