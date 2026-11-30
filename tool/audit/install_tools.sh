#!/usr/bin/env bash
# Install outside-check tools for the audit gate.
# Linux: apt-get install qpdf poppler-utils openssl
# macOS: brew install qpdf poppler (openssl ships with the OS or brew)
# Prints each tool's version on one line.
# Exits non-zero on any failure. Passes `make lint-shell`.

set -euo pipefail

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
  sudo apt-get install -y --no-install-recommends qpdf poppler-utils openssl
fi

# Print versions
qpdf --version | sed -n 1p
pdftotext -v 2>&1 | sed -n 1p
openssl version