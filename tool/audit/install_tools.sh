#!/usr/bin/env bash
# Install outside-check tools for the audit gate.
# Linux: apt-get install qpdf poppler-utils openssl python3-venv
# macOS: brew install qpdf poppler (openssl ships with the OS or brew)
# Both: pypdfium2, the PDFium witness of the render section, into a virtualenv
#       at target/pdfium/<version> (the version is pinned in tool/versions.env).
# Prints each tool's version on one line.
# Exits non-zero on any failure. Passes `make lint-shell`.

set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
# shellcheck source=/dev/null  # runtime path; not followed at lint time
. "$ROOT/tool/versions.env"

if [[ "$(uname -s)" == "Darwin" ]]; then
  # macOS
  if ! command -v brew >/dev/null 2>&1; then
    echo "Homebrew not found. Install from https://brew.sh" >&2
    exit 1
  fi
  brew install qpdf poppler
  # openssl is shipped with macOS; brew install openssl is optional
else
  # Linux (assume Debian/Ubuntu)
  sudo apt-get install -y --no-install-recommends \
    qpdf poppler-utils openssl python3-venv
fi

# pypdfium2 bundles PDFium's binaries and is never linked into the package.
# The pin is a pip pin, which pip checks against PyPI's own metadata; no sha
# is tracked.
PDFIUM_DEST="${PDFIUM_HOME:-$ROOT/target/pdfium}/$PYPDFIUM2_VERSION"
if [[ ! -x "$PDFIUM_DEST/bin/python" ]]; then
  python3 -m venv "$PDFIUM_DEST"
  "$PDFIUM_DEST/bin/python" -m pip install --quiet \
    "pypdfium2==$PYPDFIUM2_VERSION"
fi

# Print versions
"$PDFIUM_DEST/bin/python" -c \
  'import pypdfium2; print("pypdfium2", pypdfium2.version.PYPDFIUM_INFO)'
qpdf --version | sed -n 1p
pdftotext -v 2>&1 | sed -n 1p
openssl version
