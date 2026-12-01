#!/bin/sh
# vfork_group_end.sh RUN GROUP_END N: a process dying of a fault, or exiting, while a vfork child shares its memory
# (test/group_end.c), N times each way: the status must be native's and the vfork child must not outlive it by more
# than its own 20 ms. A hang is ctest's timeout. pre runs whose fault came after main's exit (stamps) may end with 3.
RUN=$1; T=$2; N=${3:-5}; bad=0; out=$(mktemp)
for i in $(seq "$N"); do
    for c in "post segv 3" "post abrt 3" "post ill 3" "pre segv 139" "pre abrt 134" "pre ill 132"; do
        set -- $c
        TE_STAMP=1 $RUN -- "$T" 64 300 "$1" "$2" vfork >/dev/null 2>"$out"; rc=$?
        e=$(sed -n 's/^@@T exit //p' "$out"); f=$(sed -n 's/^@@T fault //p' "$out")
        ok=0; [ $rc = "$3" ] && ok=1
        [ $ok = 0 ] && [ "$1" = pre ] && [ $rc = 3 ] && [ -n "$e" ] && [ -n "$f" ] && [ "$f" -gt "$e" ] && ok=1
        w=0; while pgrep -x group_end >/dev/null && [ $w -lt 20 ]; do sleep 0.1; w=$((w + 1)); done
        if pgrep -x group_end >/dev/null; then echo "$1 $2 run $i: a vfork child outlived the process"; pkill -9 -x group_end; ok=0; fi
        [ $ok = 1 ] || { echo "$1 $2 run $i: rc=$rc, want $3"; bad=1; }
    done
done
rm -f "$out"
[ $bad = 0 ] && echo PASS
exit $bad
