#!/bin/bash
# storm.sh N: test/ign_storm.c (fixed work under a storm of an ignored SIGTERM) per arm of lab/arms.sh, N runs each,
# interleaved, 60 s timeout. Per arm: the work times, and runs that did not PASS.
grep -m1 "model name" /proc/cpuinfo
N=${1:-5}
source lab/arms.sh
gcc -O2 -pthread test/ign_storm.c -o /tmp/ign_storm || exit 1
declare -A times bad
for i in $(seq $N); do for arm in $ARMS; do
  timeout -s KILL 60 ${RUN[$arm]} /tmp/ign_storm >/tmp/is.out 2>/tmp/is.err; rc=$?
  t=$(sed -n 's/^work \([0-9]*\) ms$/\1/p' /tmp/is.out)
  times[$arm]="${times[$arm]} ${t:-rc$rc}"
  grep -qx PASS /tmp/is.out || bad[$arm]=$(( ${bad[$arm]:-0} + 1 ))
done; done
for a in $ARMS; do echo "RESULT ign_storm $a: ${bad[$a]:-0} of $N bad; work ms:${times[$a]}"; done
