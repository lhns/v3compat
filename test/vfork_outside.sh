#!/bin/sh
# vfork_outside.sh RUN VFORK_OUTSIDE N: each case of test/vfork_outside.c N times, each run in its own session: one
# SIGTERM or SIGINT to the child or the group, with the default action or a handler, and SIGKILL to the group. The
# status must be native's: 0 and PASS, or 128 + the signal for the group at the default action. A hang is ctest's
# timeout.
RUN=$1; T=$2; N=${3:-3}; bad=0; out=$(mktemp)
for i in $(seq "$N"); do
    for c in "TERM child dfl 0" "TERM child handler 0" "INT child dfl 0" "TERM group dfl 143" "INT group dfl 130" \
             "TERM group handler 0" "INT group handler 0" "KILL group dfl 137"; do
        set -- $c
        # Not a group leader as a background job, so setsid runs it in place: $! is the run.
        setsid $RUN -- "$T" "$1" "$2" "$3" >"$out" 2>&1 </dev/null &
        wait $!; rc=$?
        if [ $rc != "$4" ] || { [ "$4" = 0 ] && [ "$(tail -1 "$out")" != PASS ]; }; then
            echo "$1 $2 $3 run $i: rc=$rc, want $4"; tail -3 "$out"; bad=1
        fi
    done
done
rm -f "$out"
[ $bad = 0 ] && echo PASS
exit $bad
