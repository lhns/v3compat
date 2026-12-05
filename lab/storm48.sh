#!/bin/bash
# storm48.sh N BASE FIX: lab/storm48.c natively, under DynamoRIO alone and the client on fork commits BASE and FIX,
# N runs each, interleaved; PACED=paced paces the sender. RESULT arm: ok of N, by status; the first failures' stderr.
cd "$(dirname "$0")/.." || exit 1
grep -m1 "model name" /proc/cpuinfo
N=$1; shift; declare -A CMD=([native]=""); ARMS="native"
for e in base=$1 fix=$2; do n=${e%%=*}; c=${e#*=}
  git worktree add -q /tmp/$n HEAD && sed -i "s/^set(V3COMPAT_DR_COMMIT .*)/set(V3COMPAT_DR_COMMIT $c)/" /tmp/$n/cmake/FetchDynamoRIO.cmake
  { cmake -S /tmp/$n -B /tmp/$n/build && cmake --build /tmp/$n/build -j; } >/tmp/b-$n.log 2>&1 || { tail -20 /tmp/b-$n.log; echo "RESULT broken: $n build"; exit 1; }
  CMD[$n-dr]="$HOME/.cache/v3compat/dr-$c/bin64/drrun -no_enable_reset -no_ignore_syscalls --"; CMD[$n-client]="/tmp/$n/build/inst/bin/v3compat-run --"
  ARMS="$ARMS $n-dr $n-client"
done
gcc -O2 -pthread lab/storm48.c -o /tmp/storm || exit 1
declare -A ok n codes inv
for i in $(seq $N); do for a in $ARMS; do
  n[$a]=$(( ${n[$a]:-0} + 1 ))
  timeout -s KILL 60 ${CMD[$a]} /tmp/storm 48 ${PACED:-} >/tmp/o.txt 2>/tmp/e.txt </dev/null; rc=$?
  v=$(grep -o "inv [0-9]*" /tmp/o.txt | cut -d" " -f2); inv[$a]=$(( ${inv[$a]:-0} + ${v:-0} ))
  if [ $rc = 0 ] && grep -q '^PASS' /tmp/o.txt; then ok[$a]=$(( ${ok[$a]:-0} + 1 ))
  else codes[$a]="${codes[$a]} $rc"
    echo "== $a run $i: rc=$rc $(grep -o 'Cannot correctly handle.*\|internal crash at PC [0-9a-fx]*\|^LABK.*\|^Base: [0-9a-fx]*' /tmp/e.txt | head -4 | tr '
' ' ') $(grep '^LABA' /tmp/e.txt | tail -2 | tr '
' ' ') $(head -1 /tmp/o.txt)"
  fi
done; done
for a in $ARMS; do echo "RESULT $a: ${ok[$a]:-0} of ${n[$a]} ok, inversions ${inv[$a]:-0} (failures by status:${codes[$a]})"; done
