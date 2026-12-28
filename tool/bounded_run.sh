#!/usr/bin/env bash
# Runs a command, and fails it when it has not ended after SECONDS:
#   tool/bounded_run.sh SECONDS command...
#
# A browser test's own timeouts are timers of the page. A page that the browser
# suspends, or that never yields, runs none of them, and `dart test` waits for it
# for good, so the run needs a bound from outside. The command gets its own
# process group, and the whole group is killed: `dart test`, the driver and the
# browser it started.

set -m
limit=$1
shift

"$@" &
run=$!
(
    sleep "$limit"
    echo "bounded_run: no end after ${limit} s, killing the run" >&2
    kill -KILL "-$run" 2>/dev/null
) &
watchdog=$!

wait "$run"
status=$?
kill -KILL "-$watchdog" 2>/dev/null

# A run killed here never asked its phone's browser to close, so Safari and the
# page it was on stay, holding the phone's memory into the next run. A status of
# 137 is that KILL.
if [ "$status" = 137 ]; then
    case " $* " in
        *" iphone-safari"*)
            perl -e 'alarm 60; exec @ARGV' xcrun simctl terminate \
                "${PHONE_DEVICE:-booted}" com.apple.mobilesafari >/dev/null 2>&1 ||
                echo "bounded_run: the phone's Safari could not be ended" >&2
            ;;
    esac
fi
exit "$status"  # passes: the status is the command's own
