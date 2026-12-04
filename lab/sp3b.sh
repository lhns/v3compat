#!/bin/bash
# sp3b.sh N HEAD HOLD: suspend_sig wait 48 and wait 40 (paced), natively and under DynamoRIO alone and the client on
# fork commits HEAD and HOLD (lab-only prints), N runs per cell. For a failing run: the thread roles, every change of
# the app's view of the signal per thread (LABM), each app signal's branch per thread (LABR, counted), reroutes (LABT)
# and default actions (LABD).
cd "$(dirname "$0")/.." || exit 1
grep -m1 "model name" /proc/cpuinfo
N=$1; shift; declare -A CMD=([native]=""); ARMS="native"
for e in head=$1 hold=$2; do n=${e%%=*}; c=${e#*=}
  git worktree add -q /tmp/$n HEAD && sed -i "s/^set(V3COMPAT_DR_COMMIT .*)/set(V3COMPAT_DR_COMMIT $c)/" /tmp/$n/cmake/FetchDynamoRIO.cmake
  { cmake -S /tmp/$n -B /tmp/$n/build && cmake --build /tmp/$n/build -j; } >/tmp/b-$n.log 2>&1 || { grep -m5 'error' /tmp/b-$n.log; tail -5 /tmp/b-$n.log; echo "RESULT broken: $n build"; exit 1; }
  CMD[$n-dr]="$HOME/.cache/v3compat/dr-$c/bin64/drrun -no_enable_reset -no_ignore_syscalls --"; CMD[$n-client]="/tmp/$n/build/inst/bin/v3compat-run --"
  ARMS="$ARMS $n-dr $n-client"
done
gcc -O2 -pthread lab/suspend_sig.c -o /tmp/ss || exit 1
declare -A ok n codes
for i in $(seq $N); do for s in 48 40; do for a in $ARMS; do
  k=$s.$a; n[$k]=$(( ${n[$k]:-0} + 1 ))
  timeout -s KILL 30 ${CMD[$a]} /tmp/ss wait $s >/tmp/o.txt 2>/tmp/e.txt </dev/null; rc=$?
  if [ $rc = 0 ] && grep -q '^PASS' /tmp/o.txt; then ok[$k]=$(( ${ok[$k]:-0} + 1 ))
  else codes[$k]="${codes[$k]} $rc"
    if [ $(echo ${codes[$k]} | wc -w) -le 3 ]; then echo "== wait $s $a run $i: rc=$rc"
      grep -h '^ROLE\|^LABM\|^LABT\|^LABD\|LOST\|STOLE\|Cannot' /tmp/e.txt | head -60
      grep -h '^LABR' /tmp/e.txt | sed 's/ val=[-0-9]*//; s/ code=[-0-9]*//' | sort | uniq -c | sort -rn | head -20
      tail -3 /tmp/o.txt
    fi
  fi
done; done; done
for k in $(echo "${!n[@]}" | tr ' ' '\n' | sort); do echo "RESULT wait ${k%%.*} ${k#*.}: ${ok[$k]:-0} of ${n[$k]} ok (failures by status:${codes[$k]})"; done
