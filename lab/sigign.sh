#!/bin/bash
# sigign.sh N BASE FIX: suspend_sig ign/handler/wait 48 (paced) and ignall, N runs per cell and arm, interleaved:
# native, DynamoRIO alone and the client on fork commits BASE and FIX. RESULT cell arm: ok of N, by status.
cd "$(dirname "$0")/.." || exit 1
grep -m1 "model name" /proc/cpuinfo
N=$1; shift; declare -A CMD=([native]=""); ARMS="native"
for e in base=$1 fix=$2; do n=${e%%=*}; c=${e#*=}
  git worktree add -q /tmp/$n HEAD && sed -i "s/^set(V3COMPAT_DR_COMMIT .*)/set(V3COMPAT_DR_COMMIT $c)/" /tmp/$n/cmake/FetchDynamoRIO.cmake
  { cmake -S /tmp/$n -B /tmp/$n/build && cmake --build /tmp/$n/build -j; } >/tmp/b-$n.log 2>&1 || { tail -20 /tmp/b-$n.log; echo "RESULT broken: $n build"; exit 1; }
  CMD[$n-dr]="$HOME/.cache/v3compat/dr-$c/bin64/drrun -no_enable_reset -no_ignore_syscalls --"; CMD[$n-client]="/tmp/$n/build/inst/bin/v3compat-run --"
  ARMS="$ARMS $n-dr $n-client"
done
gcc -O2 -pthread lab/suspend_sig.c -o /tmp/ss && gcc -O2 -pthread lab/ignall.c -o /tmp/ignall || exit 1
mkdir -p lab-out; declare -A ok n codes
for i in $(seq $N); do for cell in ign handler wait ignall; do for a in $ARMS; do
  k=$cell.$a; n[$k]=$(( ${n[$k]:-0} + 1 ))
  if [ $cell = ignall ]; then timeout -s KILL 30 ${CMD[$a]} /tmp/ignall >/tmp/o.txt 2>/tmp/e.txt </dev/null
  else timeout -s KILL 30 ${CMD[$a]} /tmp/ss $cell 48 >/tmp/o.txt 2>/tmp/e.txt </dev/null; fi; rc=$?
  if [ $rc = 0 ] && grep -q '^PASS' /tmp/o.txt; then ok[$k]=$(( ${ok[$k]:-0} + 1 ))
  else codes[$k]="${codes[$k]} $rc"
    [ $(echo ${codes[$k]} | wc -w) -le 2 ] && { echo "== $cell $a run $i: rc=$rc"; grep -v WARNING /tmp/e.txt | tail -4; tail -3 /tmp/o.txt; }
  fi
done; done; done
for k in $(echo "${!n[@]}" | tr ' ' '\n' | sort); do echo "RESULT ${k%%.*} ${k#*.}: ${ok[$k]:-0} of ${n[$k]} ok (failures by status:${codes[$k]})"; done
