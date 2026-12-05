|^LABK.*|^LABA.*#!/bin/bash
|^LABK.*|^LABA.*# storm48.sh N BASE FIX: lab/storm48.c natively, under DynamoRIO alone and the client on fork commits BASE and FIX,
|^LABK.*|^LABA.*# N runs each, interleaved; PACED=paced paces the sender. RESULT arm: ok of N, by status; the first failures' stderr.
|^LABK.*|^LABA.*cd "$(dirname "$0")/.." || exit 1
|^LABK.*|^LABA.*grep -m1 "model name" /proc/cpuinfo
|^LABK.*|^LABA.*N=$1; shift; declare -A CMD=([native]=""); ARMS="native"
|^LABK.*|^LABA.*for e in base=$1 fix=$2; do n=${e%%=*}; c=${e#*=}
|^LABK.*|^LABA.*  git worktree add -q /tmp/$n HEAD && sed -i "s/^set(V3COMPAT_DR_COMMIT .*)/set(V3COMPAT_DR_COMMIT $c)/" /tmp/$n/cmake/FetchDynamoRIO.cmake
|^LABK.*|^LABA.*  { cmake -S /tmp/$n -B /tmp/$n/build && cmake --build /tmp/$n/build -j; } >/tmp/b-$n.log 2>&1 || { tail -20 /tmp/b-$n.log; echo "RESULT broken: $n build"; exit 1; }
|^LABK.*|^LABA.*  CMD[$n-dr]="$HOME/.cache/v3compat/dr-$c/bin64/drrun -no_enable_reset -no_ignore_syscalls --"; CMD[$n-client]="/tmp/$n/build/inst/bin/v3compat-run --"
|^LABK.*|^LABA.*  ARMS="$ARMS $n-dr $n-client"
|^LABK.*|^LABA.*done
|^LABK.*|^LABA.*gcc -O2 -pthread lab/storm48.c -o /tmp/storm || exit 1
|^LABK.*|^LABA.*declare -A ok n codes
|^LABK.*|^LABA.*for i in $(seq $N); do for a in $ARMS; do
|^LABK.*|^LABA.*  n[$a]=$(( ${n[$a]:-0} + 1 ))
|^LABK.*|^LABA.*  timeout -s KILL 60 ${CMD[$a]} /tmp/storm 48 ${PACED:-} >/tmp/o.txt 2>/tmp/e.txt </dev/null; rc=$?
|^LABK.*|^LABA.*  if [ $rc = 0 ] && grep -q '^PASS' /tmp/o.txt; then ok[$a]=$(( ${ok[$a]:-0} + 1 ))
|^LABK.*|^LABA.*  else codes[$a]="${codes[$a]} $rc"
|^LABK.*|^LABA.*    echo "== $a run $i: rc=$rc $(grep -o 'Cannot correctly handle.*\|internal crash at PC [0-9a-fx]*\|^LABK.*\|^Base: [0-9a-fx]*' /tmp/e.txt | tr '\n' ' ') $(head -1 /tmp/o.txt)"
|^LABK.*|^LABA.*  fi
|^LABK.*|^LABA.*done; done
|^LABK.*|^LABA.*for a in $ARMS; do echo "RESULT $a: ${ok[$a]:-0} of ${n[$a]} ok (failures by status:${codes[$a]})"; done
