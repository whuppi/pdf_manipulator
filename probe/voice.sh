#!/usr/bin/env bash
# Every 30 seconds, off the machine: the page processes, the Mac, the last test.
set -u
. "$(dirname "$0")/lib.sh"
start=$SECONDS
failed=""
while :; do
  t="+$((SECONDS - start))s"
  mode="$(sed -n 's/^=== Ops: Web \([A-Za-z]*\).*/\1/p' probe-run.log 2>/dev/null | tail -1)"
  last="$(grep -E '^[0-9]+:[0-9]+ \+[0-9]+' probe-run.log 2>/dev/null | tail -1)"
  free="$(vm_stat | awk '/page size of/ {s=$8} /Pages free|Pages speculative/ {gsub("\\.","",$NF); n+=$NF} END {printf "%d", n*s/1048576}')"
  say web "$t ${mode:--} web $(web_list)"
  say mac "$t free ${free}M swap $(sysctl -n vm.swapusage | awk '{print $6}') load $(sysctl -n vm.loadavg | awk '{print $2}')"
  say test "$t ${mode:--} ${last:-no test yet}"
  if [ -z "$failed" ]; then
    case "$last" in
      *" -"[0-9]*:*) failed=1; say test "$t FIRST FAILURE ${mode:--} $last" ;;
    esac
  fi
  sleep "${VOICE_PAUSE:-30}"
done
