#!/bin/bash
# vk.sh N: vfork_kill (children SIGKILLed at random points, or at once) natively, base (/tmp/base) and fix (this
# branch's pin), interleaved. Strict: anything but PASS is bad, the status-89 ending included. Per mode and arm: bad runs
# and their statuses.
grep -m1 "model name" /proc/cpuinfo
N=${1:-12}
declare -A RUN=([native]="" [base]="/tmp/base/build/inst/bin/v3compat-run --" [fix]="build/inst/bin/v3compat-run --")
declare -A bad runs codes
for i in $(seq $N); do for m in "300" "300 zero" "5"; do for arm in native base fix; do
  k="${m// /-} $arm"; runs[$k]=$(( ${runs[$k]:-0} + 1 ))
  timeout -s KILL 120 ${RUN[$arm]} build/test/vfork_kill_dyn $m >/tmp/vk.out 2>/tmp/vk.err; rc=$?
  if [ $rc != 0 ] || [ "$(tail -1 /tmp/vk.out)" != PASS ]; then bad[$k]=$(( ${bad[$k]:-0} + 1 )); codes[$k]="${codes[$k]} $rc"; fi
done; done; done
for k in "${!runs[@]}"; do echo "RESULT vfork_kill $k: ${bad[$k]:-0} of ${runs[$k]} bad (codes:${codes[$k]})"; done | sort
