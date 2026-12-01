#!/bin/bash
# sigign.sh N: test/sig_ign.c (what an ignored signal does: no EINTR, a blocked one stays pending, an ignored SIGCHLD
# reaps, ignored across execve) per arm of lab/arms.sh, N runs each. Per arm: runs not PASS and the failing checks.
grep -m1 "model name" /proc/cpuinfo
N=${1:-10}
source lab/arms.sh
gcc -O2 -pthread test/sig_ign.c -o /tmp/sig_ign || exit 1
declare -A bad runs fails
for i in $(seq $N); do for arm in $ARMS; do
  runs[$arm]=$(( ${runs[$arm]:-0} + 1 ))
  timeout -s KILL 60 ${RUN[$arm]} /tmp/sig_ign >/tmp/si.out 2>/tmp/si.err; rc=$?
  if [ $rc != 0 ] || ! grep -qx PASS /tmp/si.out; then
    bad[$arm]=$(( ${bad[$arm]:-0} + 1 ))
    fails[$arm]="${fails[$arm]} [rc=$rc $(grep FAIL /tmp/si.out | tr '\n' ';')]"
  fi
done; done
for a in $ARMS; do echo "RESULT sig_ign $a: ${bad[$a]:-0} of ${runs[$a]} bad${fails[$a]}"; done
