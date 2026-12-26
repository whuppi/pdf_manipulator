#!/usr/bin/env bash
# Fetches the pinned veraPDF test corpus (VERAPDF_CORPUS_COMMIT in
# tool/versions.env) for the `pdfa-corpus` section of the audit gate: one
# shallow fetch of exactly that commit, sparse checkout of PDF_A-1b, PDF_A-2b
# and PDF_A-3b only. Does nothing when the folder is already there at that commit.
# Usage:  bash tool/audit/fetch_corpus.sh
# Result: <repo>/target/verapdf-corpus/<commit>/
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
# shellcheck source=/dev/null  # runtime path; not followed at lint time
. "$ROOT/tool/versions.env"

DEST="$ROOT/target/verapdf-corpus/$VERAPDF_CORPUS_COMMIT"

if [ -d "$DEST/.git" ] && [ "$(git -C "$DEST" rev-parse HEAD 2>/dev/null)" = "$VERAPDF_CORPUS_COMMIT" ]; then
  exit 0  # passes: the corpus is already there at the pinned commit
fi

rm -rf "$DEST"
mkdir -p "$DEST"
git -C "$DEST" init -q
git -C "$DEST" remote add origin https://github.com/veraPDF/veraPDF-corpus.git
git -C "$DEST" sparse-checkout set PDF_A-1b PDF_A-2b PDF_A-3b
git -C "$DEST" fetch -q --depth 1 --filter=blob:none origin "$VERAPDF_CORPUS_COMMIT"
git -C "$DEST" checkout -q FETCH_HEAD

GOT="$(git -C "$DEST" rev-parse HEAD)"
if [ "$GOT" != "$VERAPDF_CORPUS_COMMIT" ]; then
  echo "veraPDF corpus is at $GOT, expected $VERAPDF_CORPUS_COMMIT" >&2
  rm -rf "$DEST"
  exit 1
fi
