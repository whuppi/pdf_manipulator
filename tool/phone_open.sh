#!/usr/bin/env bash
# The phone's browser program of the iPhone test platforms (dart_test.yaml):
# whuppi/ci's phone_browser.sh, found on PATH, with what a silent run needs.
#
# `dart test` keeps what a browser program says and shows it only when the
# program fails, and says nothing for minutes while it waits for a page that
# never connects. So each line phone_browser.sh says, a failed try to open
# included, is stamped with the time as it comes, and once the address is
# handed over this looks for the page's connection and says when there is none
# or when it is gone. With PHONE_LOG set the lines go to that file too, which
# make follows while the tests run.
#
# Env: PHONE_LOG, the file (optional); PHONE_LOOK_PAUSE, seconds between two
# looks for the connection (default 30).
set -uo pipefail

say() {
  local line
  line="$(date -u +%H:%M:%S) $*"
  echo "$line" >&2
  if [ -n "${PHONE_LOG:-}" ]; then echo "$line" >>"$PHONE_LOG"; fi
}

port=""
for arg in "$@"; do
  case "$arg" in
    http://*:*) port="${arg#http://*:}" port="${port%%/*}" ;;
  esac
done

# Whether something holds a connection to the page's port: the page's websocket
# to the runner stays open for as long as the suite runs.
connected() { lsof -nP -iTCP:"$port" -sTCP:ESTABLISHED >/dev/null 2>&1; }

look() {
  local was=none
  while sleep "${PHONE_LOOK_PAUSE:-30}"; do
    if connected; then
      if [ "$was" != yes ]; then say "phone_open: the page is connected"; fi
      was=yes
    elif [ "$was" = yes ]; then
      say "phone_open: the page's connection to port $port is gone"
      was=gone
    elif [ "$was" = none ]; then
      say "phone_open: the address was handed over and nothing is connected to port $port"
    fi
  done
}

looker=""
end_look() {
  if [ -n "$looker" ]; then kill "$looker" 2>/dev/null || true; fi
}

lines="$(mktemp -u)"
mkfifo "$lines"
phone_browser.sh "$@" >"$lines" 2>&1 &
phone=$!
# The signal `dart test` ends a browser with: phone_browser.sh closes the page
# on it.
trap 'kill "$phone" 2>/dev/null || true' TERM INT HUP

# Read in a shell of its own, which a signal to this one does not stop: the
# lines end when phone_browser.sh does.
while IFS= read -r line; do
  say "$line"
  case "$line" in
    *" has the page "*)
      if [ -n "$port" ] && [ -z "$looker" ]; then
        look &
        looker=$!
      fi
      ;;
  esac
done <"$lines"

status=0
wait "$phone" || status=$?
end_look
rm -f "$lines"
exit "$status" # passes: the status is phone_browser.sh's own
