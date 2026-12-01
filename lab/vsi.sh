#!/bin/bash
# vsi.sh N RUNS: vfork children sent SIGTERM before their exec while the parent ignores or handles it
# (test/vfork_sigign.c), per arm of lab/arms.sh, interleaved. Per mode and arm: runs not PASS, and children that died, from the test's own count.
grep -m1 "model name" /proc/cpuinfo
N=${1:-10}; RUNS=${2:-300}
source lab/arms.sh
gcc -O2 -pthread test/vfork_sigign.c -o /tmp/vsi || exit 1
mkdir -p lab-out/err; declare -A bad died runs kept
for i in $(seq $N); do for how in clone3 vfork; do for mode in ign handler; do for arm in $ARMS; do
  k="$mode-$how $arm"; runs[$k]=$(( ${runs[$k]:-0} + 1 ))
  timeout -s KILL 300 ${RUN[$arm]} /tmp/vsi $RUNS $mode $how >/tmp/vsi.out 2>/tmp/vsi.err; rc=$?
  d=$(sed -n "s/^ok [0-9]* exec'ed, \([0-9]*\) died$/\1/p" /tmp/vsi.out)
  died[$k]=$(( ${died[$k]:-0} + ${d:-0} ))
  if [ $rc != 0 ] || [ "$(tail -1 /tmp/vsi.out)" != PASS ]; then
    bad[$k]=$(( ${bad[$k]:-0} + 1 ))
    echo "BAD $k run $i rc=$rc $(tr '\n' ' ' < /tmp/vsi.out | cut -c1-200)"
    n=${kept[$k]:-0}; if [ $n -lt 3 ]; then kept[$k]=$((n + 1)); cp /tmp/vsi.err "lab-out/err/$mode-$how.$arm.$((n + 1)).err"; fi
  fi
  echo "@@ST $mode $arm $(grep '^died' /tmp/vsi.out)"
  [ $arm = diag ] && echo "@@M $mode rc=$rc $(grep -o '^@@D [0-9]* native t=[0-9]* p=[0-9]* sig=[0-9]* dc=[0-9] started=[0-9]' /tmp/vsi.err | awk '{print $7, $8, $9}' | sort | uniq -c | tr '\n' ';')"
done; done; done; done
for k in "${!runs[@]}"; do echo "RESULT vfork_sigign $k: ${bad[$k]:-0} of ${runs[$k]} runs bad, ${died[$k]:-0} children of $(( ${runs[$k]} * RUNS )) died"; done | sort
