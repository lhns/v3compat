#!/bin/bash
# sp3ab.sh N NAME=SHA...: suspend_sig wait 48 and wait 40 (paced) and sigwaitall, natively and under DynamoRIO alone and
# the client on each named fork commit, N runs per cell, interleaved. RESULT test arm: ok of N, by status (137: hang).
cd "$(dirname "$0")/.." || exit 1
grep -m1 "model name" /proc/cpuinfo
N=$1; shift; declare -A CMD=([native]=""); ARMS="native"
for e in "$@"; do n=${e%%=*}; c=${e#*=}
  git worktree add -q /tmp/$n HEAD && sed -i "s/^set(V3COMPAT_DR_COMMIT .*)/set(V3COMPAT_DR_COMMIT $c)/" /tmp/$n/cmake/FetchDynamoRIO.cmake
  { cmake -S /tmp/$n -B /tmp/$n/build && cmake --build /tmp/$n/build -j; } >/tmp/b-$n.log 2>&1 || { grep -m5 error /tmp/b-$n.log; echo "RESULT broken: $n build"; exit 1; }
  CMD[$n-dr]="$HOME/.cache/v3compat/dr-$c/bin64/drrun -no_enable_reset -no_ignore_syscalls --"; CMD[$n-client]="/tmp/$n/build/inst/bin/v3compat-run --"
  ARMS="$ARMS $n-dr $n-client"
done
gcc -O2 -pthread lab/suspend_sig.c -o /tmp/ss && gcc -O2 -pthread lab/sigwaitall.c -o /tmp/swa || exit 1
declare -A RUN=([48]="/tmp/ss wait 48" [40]="/tmp/ss wait 40" [all]=/tmp/swa)
declare -A ok n codes
for i in $(seq $N); do for s in ${TESTS:-48 40 all}; do for a in $ARMS; do
  k=$s.$a; n[$k]=$(( ${n[$k]:-0} + 1 ))
  timeout -s KILL 30 ${CMD[$a]} ${RUN[$s]} >/tmp/o.txt 2>/tmp/e.txt </dev/null; rc=$?
  if [ $rc = 0 ] && grep -q '^PASS' /tmp/o.txt; then ok[$k]=$(( ${ok[$k]:-0} + 1 ))
  else codes[$k]="${codes[$k]} $rc"
    [ $(echo ${codes[$k]} | wc -w) -le 2 ] && { echo "== $s $a run $i: rc=$rc"; grep -h 'LOST\|STOLE\|ORDER\|EXTRA\|Cannot' /tmp/e.txt | head -3; }
  fi
done; done; done
for k in $(echo "${!n[@]}" | tr ' ' '\n' | sort); do echo "RESULT ${k%%.*} ${k#*.}: ${ok[$k]:-0} of ${n[$k]} ok (failures by status:${codes[$k]})"; done
