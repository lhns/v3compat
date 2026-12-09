#!/bin/bash
# holddump.sh MODE COMMIT...: lab/defer/hold48.c MODE natively, then under DynamoRIO alone and the client at each fork
# COMMIT; a run alive at 15 s gets each thread's state, wchan, SigPnd/SigBlk/ShdPnd, SigQ, and gdb backtraces with
# DynamoRIO's symbols, then is killed. RESULT commit mode arm: rc and seconds.
cd "$(dirname "$0")/.." || exit 1
grep -m1 "model name" /proc/cpuinfo; echo "sigpending limit $(ulimit -i)"
M=$1; shift
gcc -O2 -g -pthread lab/defer/hold48.c -o /tmp/hold48 || exit 1
s=$SECONDS; timeout 20 /tmp/hold48 $M; echo "RESULT native $M: rc=$? $((SECONDS - s)) s"
for c in "$@"; do
  git worktree add -q /tmp/w$c HEAD && sed -i "s/^set(V3COMPAT_DR_COMMIT .*)/set(V3COMPAT_DR_COMMIT $c)/" /tmp/w$c/cmake/FetchDynamoRIO.cmake
  { cmake -S /tmp/w$c -B /tmp/w$c/build && cmake --build /tmp/w$c/build -j; } >/tmp/b.log 2>&1 || { tail -20 /tmp/b.log; echo "RESULT broken: $c"; continue; }
  D=$HOME/.cache/v3compat/dr-$c
  sym=$(ls $D/lib64/release/libdynamorio.so.debug 2>/dev/null || echo $D/lib64/release/libdynamorio.so)
  for rep in 1 2 3; do for arm in dr cl; do
    if [ $arm = dr ]; then cmd="$D/bin64/drrun -no_enable_reset -no_ignore_syscalls -- /tmp/hold48 $M"; else cmd="/tmp/w$c/build/inst/bin/v3compat-run -- /tmp/hold48 $M"; fi
    s=$SECONDS; $cmd >/tmp/o 2>&1 & d=$!; t=0
    while kill -0 $d 2>/dev/null && [ $t -lt 15 ]; do sleep 1; t=$((t+1)); done
    if kill -0 $d 2>/dev/null; then
      p=$(pgrep -n -x hold48)
      echo "== $c $arm alive at 15 s, pid $p: $(grep 'SigQ\|ShdPnd\|VmRSS' /proc/$p/status | tr '\n\t' '  ')"
      for t in $(ls /proc/$p/task); do echo "   $t $(cut -d' ' -f3,14,15 /proc/$p/task/$t/stat) $(cat /proc/$p/task/$t/wchan) $(grep 'SigPnd\|SigBlk' /proc/$p/task/$t/status | tr -d '\t' | tr '\n' ' ')"; done
      lb=$(grep -m1 'libdynamorio.so' /proc/$p/maps | cut -d- -f1)
      sudo timeout 120 gdb -q -batch -p $p -ex "add-symbol-file $sym -o 0x$lb-0x71000000" -ex 'thread apply all bt 20' 2>&1 | grep '^#\|^Thread' | head -120
      kill -9 $p $d; wait $d 2>/dev/null; echo "RESULT $c $M $arm: hung"
    else wait $d; echo "RESULT $c $M $arm: rc=$? $((SECONDS - s)) s $(grep -v '^LAB\|WARNING' /tmp/o | head -c 200 | tr '\n' ' ')"; grep '^LAB' /tmp/o | tail -8; fi
  done; done
done
