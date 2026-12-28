# shellcheck shell=bash
# Shared by the voice and the steps between the modes. VOICE_TAG names the job;
# VOICE_DRY=1 prints and sends nothing.

limited() { local s="$1"; shift; perl -e 'alarm shift; exec @ARGV' "$s" "$@" 2>/dev/null; }

say() { # context, text
  local text="${2:0:139}"
  echo "$1-${VOICE_TAG:-x}: $text"
  if [ "${VOICE_DRY:-0}" != 1 ]; then
    limited 30 gh api "repos/$GITHUB_REPOSITORY/statuses/$GITHUB_SHA" \
      -f state=pending -f "context=$1-${VOICE_TAG:-x}" -f "description=$text" >/dev/null || true
  fi
}

web_pids() { ps -Ao pid=,command= | awk '/WebKit.WebContent/ && !/awk/ {print $1}'; }

# Every page process: pid, age, footprint.
web_list() {
  local pid age foot out="" n=0
  for pid in $(web_pids); do
    n=$((n + 1))
    age="$(ps -o etime= -p "$pid" | tr -d ' ')"
    foot="$(limited 20 footprint -p "$pid" | sed -n 's/.*Footprint: \([0-9.]* [KMG]B\).*/\1/p' | head -1 | tr -d ' ')"
    out="$out $pid/$age/${foot:-?}"
  done
  echo "$n:$out"
}
