#!/bin/bash
# stormhang.sh RUNS MAXH: storm48 unpaced under DynamoRIO alone (the pinned fork, built into build/). A run alive at
# 40 s gets: two samples 5 s apart (each task's state, utime, stime, wchan, SigPnd; SigQ, ShdPnd); the app's sent and
# got read from its memory at both; a 3 s perf profile of each thread (where its time goes: DR, the code cache, the
# kernel); then gdb backtraces of every thread, and is killed. Stops after MAXH hangs. RESULT: hangs of runs.
cd "$(dirname "$0")/.." || exit 1
grep -m1 "model name" /proc/cpuinfo
c=$(sed -n 's/^set(V3COMPAT_DR_COMMIT \(.*\))/\1/p' cmake/FetchDynamoRIO.cmake)
DR=$HOME/.cache/v3compat/dr-$c; SYM=$(ls $DR/lib64/release/libdynamorio.so.debug 2>/dev/null || echo $DR/lib64/release/libdynamorio.so)
[ -x $DR/bin64/drrun ] || { cmake -S . -B build >/dev/null && cmake --build build -j >/dev/null; } || { echo "RESULT broken: build"; exit 1; }
gcc -O2 -g -pthread lab/defer/storm48o.c -o /tmp/storm || exit 1
sudo sysctl -q kernel.perf_event_paranoid=-1
sudo perf buildid-cache -a $SYM 2>/dev/null
cat > /tmp/rd.py <<'EOF'
import sys
pid, *names = sys.argv[1:]
base = None
for l in open(f'/proc/{pid}/maps'):
    f = l.split()
    if len(f) >= 6 and f[5] == '/tmp/storm' and int(f[2], 16) == 0:
        base = int(f[0].split('-')[0], 16); break
syms = {}
import subprocess
for l in subprocess.run(['nm', '/tmp/storm'], capture_output=True, text=True).stdout.splitlines():
    p = l.split()
    if len(p) == 3: syms[p[2]] = int(p[0], 16)
m = open(f'/proc/{pid}/mem', 'rb')
out = []
for n in names:
    m.seek(base + syms[n]); out.append(f'{n}={int.from_bytes(m.read(4), "little", signed=True)}')
print(' '.join(out))
EOF
sample() {
  local p=$1
  echo "  tasks=$(ls /proc/$p/task | wc -l) $(grep 'SigQ\|ShdPnd' /proc/$p/status | tr '\n\t' '  ') $(sudo python3 /tmp/rd.py $p sent got stop 2>&1 | tail -1)"
  for t in $(ls /proc/$p/task | sort -n); do
    echo "    $t $(cut -d' ' -f3,14,15 /proc/$p/task/$t/stat 2>/dev/null) $(cat /proc/$p/task/$t/wchan 2>/dev/null) $(grep SigPnd /proc/$p/task/$t/status | tr -d '\t')"
  done | head -80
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
    for t in $(ls /proc/$d/task | sort -n); do
      echo " perf thread $t"
      sudo timeout 20 perf record -q -e cpu-clock -t $t -o /tmp/perf.$t -- sleep 3 >/dev/null 2>&1
      sudo perf report -q -i /tmp/perf.$t --stdio --sort dso,sym 2>/dev/null | grep -v '^$\|^#' | head -14 | cut -c1-150
    done
    base=$(grep -m1 'libdynamorio.so' /proc/$d/maps | cut -d- -f1)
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
