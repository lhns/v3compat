#!/bin/sh
# vfork_kill.sh RUN VFORK_KILL KILLS: vfork children SIGKILLed at random points, then at once, by a thread of the process:
# each run must PASS, as natively. Then by another process, whose kills DynamoRIO does not see: a child killed so while
# holding a lock of DynamoRIO's ends the process with status 89 and says so (docs/plan.md), which is logged, not
# failed; anything else but PASS fails. A hang is ctest's timeout.
RUN=$1; T=$2; K=$3; err=$(mktemp); bad=0
one() {  # one LABEL ARGS...: sets r to pass, refused or bad
    label=$1; shift
    out=$($RUN -- "$T" "$@" 2>"$err"); rc=$?
    if [ $rc = 0 ] && [ "$(echo "$out" | tail -1)" = PASS ]; then r=pass
    elif [ $rc = 89 ] && grep -q 'killed holding a DynamoRIO lock' "$err"; then r=refused
    else r=bad; echo "$label: rc=$rc"; echo "$out" | tail -3; head -c 2000 "$err"; fi
    echo "$label: $r"
}
one "$K kills at random points" "$K"; [ $r = pass ] || bad=1
one "$K kills at once" "$K" zero; [ $r = pass ] || bad=1
one "$K kills from outside" "$K" random outside; [ $r = bad ] && bad=1
rm -f "$err"
[ "$bad" = 0 ] && echo PASS
exit $bad
