#!/bin/bash
# stormhang.sh RUNS MAXH: storm48 unpaced under DynamoRIO alone (the pinned fork, built into build/). A run alive at
# 40 s gets two samples 5 s apart (each task's state, utime, stime, wchan, SigPnd; SigQ, ShdPnd), the app's sent and
# got and each thread's DR pending count twice 5 s apart, and gdb backtraces of every thread, then is killed. Stops
# after MAXH hangs. RESULT: hangs of runs.
cd "$(dirname "$0")/.." || exit 1
grep -m1 "model name" /proc/cpuinfo
c=$(sed -n 's/^set(V3COMPAT_DR_COMMIT \(.*\))/\1/p' cmake/FetchDynamoRIO.cmake)
DR=$HOME/.cache/v3compat/dr-$c; SYM=$(ls $DR/lib64/release/libdynamorio.so.debug 2>/dev/null || echo $DR/lib64/release/libdynamorio.so)
[ -x $DR/bin64/drrun ] || { cmake -S . -B build >/dev/null && cmake --build build -j >/dev/null; } || { echo "RESULT broken: build"; exit 1; }
gcc -O2 -g -pthread lab/defer/storm48o.c -o /tmp/storm || exit 1
sample() {
  local p=$1
  echo "  tasks=$(ls /proc/$p/task | wc -l) $(grep 'SigQ\|ShdPnd' /proc/$p/status | tr '\n\t' '  ')"
  for t in $(ls /proc/$p/task | sort -n); do
    echo "    $t $(cut -d' ' -f3,14,15 /proc/$p/task/$t/stat 2>/dev/null) $(cat /proc/$p/task/$t/wchan 2>/dev/null) $(grep SigPnd /proc/$p/task/$t/status | tr -d '\t')"
  done | head -80
}
counters() {
  local d=$1 base=$2
  local cmds=(-ex "add-symbol-file $SYM -o 0x$base-0x71000000" -ex 'p sent' -ex 'p got' -ex 'p stop')
  for t in $(ls /proc/$d/task); do
    cmds+=(-ex "p/d $t")
    cmds+=(-ex "p ((thread_sig_info_t *)((thread_record_t *)thread_lookup($t))->dcontext->signal_field)->num_pending")
    cmds+=(-ex "p ((thread_record_t *)thread_lookup($t))->dcontext->signals_pending")
  done
  sudo timeout 60 gdb -q -batch -p $d "${cmds[@]}" 2>&1 | grep '^\$' | tr '\n' ' '
  echo
}
h=0; n=0
for k in $(seq $1); do
  n=$k
  $DR/bin64/drrun -no_enable_reset -no_ignore_syscalls -- /tmp/storm 48 >/tmp/o 2>/tmp/e &
  d=$!
  for s in $(seq 40); do sleep 1; kill -0 $d 2>/dev/null || break; done
  if kill -0 $d 2>/dev/null; then
    h=$((h+1)); echo "== run $k alive at 40 s (pid $d) $(head -c 200 /tmp/o | tr '\n' ' ')"
    echo " sample A"; sample $d; sleep 5; echo " sample B"; sample $d
    base=$(grep -m1 'libdynamorio.so' /proc/$d/maps | cut -d- -f1)
    echo " counters 1: $(counters $d $base)"; sleep 5; echo " counters 2: $(counters $d $base)"
    sudo timeout 180 gdb -q -batch -p $d -ex "add-symbol-file $SYM -o 0x$base-0x71000000" -ex 'thread apply all bt 14' 2>&1 \
      | grep '^#\|^Thread' | head -300
    echo " sample C"; sample $d
    kill -9 $d 2>/dev/null; wait $d 2>/dev/null
    [ $h -ge $2 ] && break
  else
    wait $d; echo "== run $k rc=$? $(head -1 /tmp/o)"
  fi
done
echo "RESULT hangs $h of $n"
