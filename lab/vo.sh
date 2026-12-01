#!/bin/bash
# vo.sh N: test/vfork_outside.c (one signal from another process while vfork children keep starting) per arm of
# lab/arms.sh, interleaved, each run in its own session. Cases: TERM and INT to the child or to the group, with the
# default action or a handler, and KILL to the group. Per case and arm: bad runs (status not native's) by status.
grep -m1 "model name" /proc/cpuinfo
N=${1:-20}
source lab/arms.sh
gcc -O2 test/vfork_outside.c -o /tmp/vo || exit 1
want() { case "$1" in *" child "*) echo 0;; "TERM group dfl") echo 143;; "INT group dfl") echo 130;; "KILL group dfl") echo 137;; *) echo 0;; esac; }
declare -A bad runs codes hits
for i in $(seq $N); do for c in "TERM child dfl" "TERM child handler" "INT child dfl" "TERM group dfl" "INT group dfl" "TERM group handler" "INT group handler" "KILL group dfl"; do for arm in $ARMS; do
  k="${c// /-} $arm"; runs[$k]=$(( ${runs[$k]:-0} + 1 ))
  # Not a group leader as a background job, so setsid execs in place: $! is the run itself.
  setsid bash -c "exec ${RUN[$arm]} /tmp/vo $c" >/tmp/vo.out 2>/tmp/vo.err </dev/null &
  pid=$!; t=0
  while kill -0 $pid 2>/dev/null && [ $t -lt 600 ]; do sleep 0.1; t=$((t+1)); done
  if kill -0 $pid 2>/dev/null; then kill -9 -- -$pid 2>/dev/null; wait $pid 2>/dev/null; rc=hang; else wait $pid; rc=$?; fi
  w=$(want "$c")
  # A hit: to a child, it died of the signal or ran the handler; to the group, a handler ran or we ended as natively.
  l=$(grep '^sent' /tmp/vo.out); hit=0
  case "$c" in *child*|*handler*) echo "$l" | grep -qE 'died [1-9]|handled [1-9]' && hit=1;;
    *) [ "$rc" = "$w" ] && hit=1;; esac
  hits[$k]=$(( ${hits[$k]:-0} + hit ))
  if [ $rc != $w ] || { [ $w = 0 ] && [ "$(tail -1 /tmp/vo.out)" != PASS ]; }; then
    bad[$k]=$(( ${bad[$k]:-0} + 1 )); codes[$k]="${codes[$k]} $rc"
    echo "BAD $k run $i rc=$rc $(tail -2 /tmp/vo.out | tr '\n' ' ') $(head -c 200 /tmp/vo.err | tr '\n' ' ')"
  fi
done; done; done
for k in "${!runs[@]}"; do echo "RESULT vfork_outside $k: ${bad[$k]:-0} of ${runs[$k]} bad, ${hits[$k]:-0} hit (codes:${codes[$k]})"; done | sort
