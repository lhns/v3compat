#!/bin/bash
# rc40.sh N COMMIT: suspend_sig ign/handler/wait 48 under DynamoRIO alone on COMMIT (a lab-only print before the
# "default action in native thread" exit), N runs per mode. Prints every LABN line with its run, and the counts.
cd "$(dirname "$0")/.." || exit 1
grep -m1 "model name" /proc/cpuinfo
N=$1; c=$2
git worktree add -q /tmp/w HEAD && sed -i "s/^set(V3COMPAT_DR_COMMIT .*)/set(V3COMPAT_DR_COMMIT $c)/" /tmp/w/cmake/FetchDynamoRIO.cmake
{ cmake -S /tmp/w -B /tmp/w/build && cmake --build /tmp/w/build -j; } >/tmp/b.log 2>&1 || { tail -20 /tmp/b.log; echo "RESULT broken"; exit 1; }
DR=$HOME/.cache/v3compat/dr-$c; L=$DR/lib64/release/libdynamorio.so
gcc -O2 -pthread lab/suspend_sig.c -o /tmp/ss || exit 1
declare -A n40 nall
for i in $(seq $N); do for m in ign handler wait; do
  timeout -s KILL 30 $DR/bin64/drrun -no_enable_reset -no_ignore_syscalls -- /tmp/ss $m 48 >/dev/null 2>/tmp/e.txt </dev/null; rc=$?
  nall[$m]=$(( ${nall[$m]:-0} + 1 ))
  if [ $rc = 40 ]; then n40[$m]=$(( ${n40[$m]:-0} + 1 )); echo "== $m run $i"; grep -h 'LABN\|Cannot' /tmp/e.txt
    for off in $(grep -o 'droff=0x[0-9a-f]*' /tmp/e.txt | head -1 | cut -d= -f2) $(grep -o '^LABS 0x[0-9a-f]*' /tmp/e.txt | cut -d' ' -f2); do echo "  $off $(addr2line -f -e $L $off | head -1)"; done
  fi
done; done
for m in ign handler wait; do echo "RESULT $m: rc 40 in ${n40[$m]:-0} of ${nall[$m]}"; done
