#!/bin/bash
# sp3.sh N COMMIT: suspend_sig wait 48 (paced) under DynamoRIO alone and the client on COMMIT, N runs each.
# Prints the test's STOLE/LOST lines, DR's LABD lines (default action for 48, symbolized) and, for a run alive
# after 30 s, every thread's kernel stack and gdb backtrace.
cd "$(dirname "$0")/.." || exit 1
grep -m1 "model name" /proc/cpuinfo
N=$1; c=$2; sudo sysctl -q kernel.yama.ptrace_scope=0
git worktree add -q /tmp/w HEAD && sed -i "s/^set(V3COMPAT_DR_COMMIT .*)/set(V3COMPAT_DR_COMMIT $c)/" /tmp/w/cmake/FetchDynamoRIO.cmake
{ cmake -S /tmp/w -B /tmp/w/build && cmake --build /tmp/w/build -j; } >/tmp/b.log 2>&1 || { tail -20 /tmp/b.log; echo "RESULT broken"; exit 1; }
DR=$HOME/.cache/v3compat/dr-$c; L=$DR/lib64/release/libdynamorio.so
gcc -O2 -pthread lab/suspend_sig.c -o /tmp/ss || exit 1
declare -A CMD=([dr]="$DR/bin64/drrun -no_enable_reset -no_ignore_syscalls --" [client]="/tmp/w/build/inst/bin/v3compat-run --")
symarg() { local base lib
  base=$(awk '/libdynamorio.so/ && $3 == "00000000" {print $1; exit}' /proc/$1/maps 2>/dev/null | cut -d- -f1)
  lib=$(awk '/libdynamorio.so/ {print $6; exit}' /proc/$1/maps 2>/dev/null)
  [ -n "$base" ] && [ -f "$lib.debug" ] && echo "-ex \"add-symbol-file $lib.debug -o $(printf '0x%x' $((0x$base - 0x71000000)))\""; }
declare -A res
for i in $(seq $N); do for a in dr client; do
  ( exec ${CMD[$a]} /tmp/ss wait 48 ) >/tmp/o.txt 2>/tmp/e.txt </dev/null & pid=$!
  for k in $(seq 300); do kill -0 $pid 2>/dev/null || break; sleep 0.1; done
  if kill -0 $pid 2>/dev/null; then rc=hang
    echo "== $a run $i: hang"; grep -h 'STOLE\|LOST' /tmp/e.txt | head -5
    for t in /proc/$pid/task/*; do echo "-- task ${t##*/} syscall=$(cut -d' ' -f1 $t/syscall 2>/dev/null) $(grep -E '^(SigPnd|ShdPnd|SigBlk)' $t/status | tr '\n' ' ')"; sudo cat $t/stack 2>/dev/null | head -4; done
    eval timeout 90 gdb -q -batch -p $pid $(symarg $pid) -ex "'thread apply all bt 14'" 2>&1 | grep -E '^#|^Thread' | head -150
    kill -9 $pid; wait $pid 2>/dev/null
  else wait $pid; rc=$?
    if [ $rc != 0 ]; then echo "== $a run $i: rc=$rc"; grep -h 'STOLE\|LOST\|LABD\|Cannot' /tmp/e.txt | head -8
      for off in $(grep -o '^LABS 0x[0-9a-f]*' /tmp/e.txt | cut -d' ' -f2); do echo "  $off $(addr2line -f -e $L $off | head -1)"; done
      tail -3 /tmp/o.txt; fi
  fi
  res[$a]="${res[$a]} $rc"
done; done
for a in dr client; do echo "RESULT $a: $(echo ${res[$a]} | tr ' ' '\n' | sort | uniq -c | tr '\n' ' ')"; done
