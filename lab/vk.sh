#!/bin/bash
# vk.sh N: vfork_kill (children SIGKILLed at random points, or at once, by a thread or by another process) per arm of
# lab/arms.sh, interleaved. Strict: anything but PASS is bad, the status-89 ending included. Per mode and arm: bad runs
# and their statuses.
grep -m1 "model name" /proc/cpuinfo
N=${1:-12}
source lab/arms.sh
gcc -O2 -pthread test/vfork_kill.c -o /tmp/vk || exit 1
declare -A bad runs codes
for i in $(seq $N); do for m in "300" "300 zero" "5" "300 random outside" "300 zero outside"; do for arm in $ARMS; do
  k="${m// /-} $arm"; runs[$k]=$(( ${runs[$k]:-0} + 1 ))
  timeout -s KILL 120 ${RUN[$arm]} /tmp/vk $m >/tmp/vk.out 2>/tmp/vk.err; rc=$?
  if [ $rc != 0 ] || [ "$(tail -1 /tmp/vk.out)" != PASS ]; then bad[$k]=$(( ${bad[$k]:-0} + 1 )); codes[$k]="${codes[$k]} $rc"; fi
done; done; done
for k in "${!runs[@]}"; do echo "RESULT vfork_kill $k: ${bad[$k]:-0} of ${runs[$k]} bad (codes:${codes[$k]})"; done | sort
