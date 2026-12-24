#!/usr/bin/env bash
# Holds a debug runner open until its stop file exists: the session ends when
# someone touches the file. Usage: keep_alive.sh [stop-file]  (default /tmp/stop)
set -euo pipefail

stop="${1:-/tmp/stop}"
echo "SSH session open. Touch $stop to end."
while [ ! -f "$stop" ]; do
  sleep 10
done
