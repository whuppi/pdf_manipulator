#!/usr/bin/env bash
# Install the outside-check tools of the audit gate that are missing: qpdf,
# poppler (pdftotext and the rest) and openssl. A tool already on PATH is never
# installed again or upgraded, so a dev machine keeps the version it has.
# Linux: apt-get install of the missing ones
# macOS: brew install of the missing ones (openssl ships with the OS)
# pypdfium2 has its own script (install_pdfium.sh), veraPDF too
# (install_verapdf.sh).
# Prints each tool's version on one line.
# Exits non-zero on any failure. Passes `make lint-shell`.

set -euo pipefail

missing_pkgs=()
command -v qpdf >/dev/null 2>&1 || missing_pkgs+=("qpdf")
if [[ "$(uname -s)" == "Darwin" ]]; then
  command -v pdftotext >/dev/null 2>&1 || missing_pkgs+=("poppler")
  # openssl is shipped with macOS
  if [[ ${#missing_pkgs[@]} -gt 0 ]]; then
    if ! command -v brew >/dev/null 2>&1; then
      echo "Homebrew not found. Install from https://brew.sh" >&2
      exit 1
    fi
    brew install "${missing_pkgs[@]}"
  fi
else
  # Linux (assume Debian/Ubuntu)
  command -v pdftotext >/dev/null 2>&1 || missing_pkgs+=("poppler-utils")
  command -v openssl >/dev/null 2>&1 || missing_pkgs+=("openssl")
  if [[ ${#missing_pkgs[@]} -gt 0 ]]; then
    sudo apt-get install -y --no-install-recommends "${missing_pkgs[@]}"
  fi
fi

qpdf --version | sed -n 1p
pdftotext -v 2>&1 | sed -n 1p
openssl version
