#!/usr/bin/env bash
# ────────────────────────────────────────────────────────────────────
# run_web_test.sh — Run one flutter drive web integration test.
#
# Uses -d web-server: Flutter serves the app, chromedriver manages
# one Chrome instance. No DWDS, no dual-Chrome, no AppConnection
# race. The page is isolated (COOP and COEP headers, the way a real app's
# server sends them) for atomics and for no other mode; no browser flag grants
# SharedArrayBuffer to a page that is not isolated.
#
# Usage:
#   run_web_test.sh <mode> <flutter_cmd...>
#
#   mode         jspi | atomics | opfs | asyncify
#   flutter_cmd  e.g. "fvm flutter"
#
# Called by:  Makefile targets (test-example-web-*)
# Run from:   package root
# ────────────────────────────────────────────────────────────────────
set -uo pipefail

MODE="$1"
shift
FLUTTER=("$@")

LOG="/tmp/_pdf_web_test.log"
: > "$LOG"


# ═══════════════════════════════════════════════════════════════════
# 1. Start chromedriver
# ═══════════════════════════════════════════════════════════════════

chromedriver --port=4444 &>/dev/null &
CD_PID=$!
# Wait for chromedriver to bind :4444 by polling its status endpoint, not a
# fixed sleep that races on a loaded runner.
for _ in $(seq 1 50); do
  curl -fsS --max-time 1 http://127.0.0.1:4444/status >/dev/null 2>&1 && break
  sleep 0.2
done


# ═══════════════════════════════════════════════════════════════════
# 2. Run flutter drive (-d web-server, single Chrome via chromedriver)
# ═══════════════════════════════════════════════════════════════════

cd example || exit 1
# The headers Flutter's own --cross-origin-isolation sends, which `flutter
# drive` does not read: --web-header puts them on every response. Every other
# mode gets none, the page an app without them has.
ISOLATED=false
ISOLATION=()
if [ "$MODE" = atomics ]; then
    ISOLATED=true
    ISOLATION=(
        --web-header=Cross-Origin-Opener-Policy=same-origin
        --web-header=Cross-Origin-Embedder-Policy=credentialless)
fi
"${FLUTTER[@]}" drive \
    --driver=test_driver/integration_test.dart \
    --target=integration_test/pdf_smoke_test.dart \
    --dart-define=PDF_IO_MODE="$MODE" \
    --dart-define=PDF_PAGE_ISOLATED="$ISOLATED" \
    -d web-server \
    --browser-name=chrome \
    --driver-port=4444 \
    ${ISOLATION[@]+"${ISOLATION[@]}"} \
    --web-browser-flag=--no-sandbox 2>&1 | tee "$LOG" &
DRIVE_PID=$!


# ═══════════════════════════════════════════════════════════════════
# 3. Poll log for terminal line
# ═══════════════════════════════════════════════════════════════════

# A drive that never reaches a terminal line would block the whole gate;
# the deadline turns a hang into a loud failure (the log says where it
# stopped). Ten minutes covers a cold web build on a loaded runner.
DEADLINE=$((SECONDS + ${WEB_TEST_DEADLINE:-600}))
while kill -0 "$DRIVE_PID" 2>/dev/null; do
    if grep -qE 'All tests passed|Application finished' "$LOG" 2>/dev/null; then
        break
    fi
    if [ "$SECONDS" -ge "$DEADLINE" ]; then
        echo "=== Example web $MODE: no terminal line after $((SECONDS)) s — killing the drive ==="
        break
    fi
    sleep 0.3
done


# ═══════════════════════════════════════════════════════════════════
# 4. Cleanup
# ═══════════════════════════════════════════════════════════════════

kill "$DRIVE_PID" 2>/dev/null; wait "$DRIVE_PID" 2>/dev/null
# chromedriver forks the browser; killing chromedriver alone orphans it,
# and every orphan keeps a core busy until someone notices.
pkill -TERM -P "$CD_PID" 2>/dev/null
kill "$CD_PID"    2>/dev/null; wait "$CD_PID"    2>/dev/null

rm -f flutter_*.log


# ═══════════════════════════════════════════════════════════════════
# 5. Report result
# ═══════════════════════════════════════════════════════════════════

if grep -q 'All tests passed' "$LOG"; then
    echo "=== Example web $MODE: All tests passed ==="
    exit 0  # passes: the log says every test passed
else
    echo "=== Example web $MODE: FAILED ==="
    cat "$LOG"
    exit 1
fi
