#!/bin/bash
# stormhangcl.sh ROUNDS MAXH BASE FIX: storm48 timed (2 s of joins) and unpaced under the client, BASE against FIX
# (fork commits), interleaved. A run alive at 20 s gets samples at 20 and 23 s (each task's state, utime, stime,
# wchan, syscall, SigPnd; SigQ, ShdPnd; the app's sent, got, joins and stop read from its memory), a 2 s perf
# profile of main and the sender (and of each arm's first timed run at 0.5 s), gdb backtraces of every thread, then samples at 60 and 120 s; it is killed at 180 s.
# Whether it ends by itself, and when, tells a slow run from a stall. After MAXH such runs per arm, runs are only
# timed (killed at 60 s, as deferab). With a lab fork commit, each sample also shows each thread's last LABP counters. RESULT arm cell: ended under 20 s, ended later by itself (seconds), killed.
cd "$(dirname "$0")/.." || exit 1
grep -m1 "model name" /proc/cpuinfo
N=$1; MAXH=$2; shift 2; declare -A CL DRD
gcc -O2 -g -pthread lab/defer/storm48o.c -o /tmp/storm || exit 1
sudo sysctl -q kernel.perf_event_paranoid=-1
for e in base=$1 fix=$2; do n=${e%%=*}; c=${e#*=}
  git worktree add -q /tmp/$n HEAD && sed -i "s/^set(V3COMPAT_DR_COMMIT .*)/set(V3COMPAT_DR_COMMIT $c)/" /tmp/$n/cmake/FetchDynamoRIO.cmake
  { cmake -S /tmp/$n -B /tmp/$n/build && cmake --build /tmp/$n/build -j; } >/tmp/b-$n.log 2>&1 || { tail -20 /tmp/b-$n.log; echo "RESULT broken: $n build"; exit 1; }
  CL[$n]="/tmp/$n/build/inst/bin/v3compat-run --"; DRD[$n]=$HOME/.cache/v3compat/dr-$c
  s=$(ls ${DRD[$n]}/lib64/release/libdynamorio.so.debug 2>/dev/null || echo ${DRD[$n]}/lib64/release/libdynamorio.so)
  sudo perf buildid-cache -a $s 2>/dev/null
done
cat > /tmp/rd.py <<'EOF'
import sys, subprocess
pid, *names = sys.argv[1:]
base = None
for l in open(f'/proc/{pid}/maps'):
    f = l.split()
    if len(f) >= 6 and f[5] == '/tmp/storm' and int(f[2], 16) == 0:
        base = int(f[0].split('-')[0], 16); break
syms = {}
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
  local p=$1 t
  echo "  t=$2 tasks=$(ls /proc/$p/task 2>/dev/null | wc -l) $(grep 'SigQ\|ShdPnd\|VmRSS' /proc/$p/status 2>/dev/null | tr '\n\t' '  ') $(sudo python3 /tmp/rd.py $p sent got joins stop 2>&1 | tail -1)"
  for t in $(grep -o "LABP tid=[0-9]*" /tmp/e 2>/dev/null | sort -u | cut -d= -f2); do grep "LABP tid=$t " /tmp/e | tail -1 | sed "s/^/    /"; done
  for t in $(ls /proc/$p/task 2>/dev/null | sort -n); do
    echo "    $t $(cut -d' ' -f3,14,15 /proc/$p/task/$t/stat 2>/dev/null) $(cat /proc/$p/task/$t/wchan 2>/dev/null) sys=$(sudo cut -d' ' -f1 /proc/$p/task/$t/syscall 2>/dev/null) $(grep SigPnd /proc/$p/task/$t/status 2>/dev/null | tr -d '\t')"
  done | head -40
}
# A 2 s profile of the main thread (the pid) and the sender: where its time goes (DR, the cache, the kernel).
profile() {
  for tid in $1 $(( $1 + 2 )); do
    echo " perf thread $tid"
    sudo timeout 20 perf record -q -F 4999 -e cpu-clock -t $tid -o /tmp/perf.$tid -- sleep 2 >/dev/null 2>&1
    sudo perf report -q -i /tmp/perf.$tid --stdio --sort dso,sym 2>&1 | grep -v '^$\|^#' | head -30; sudo perf report -q -i /tmp/perf.$tid --stdio --sort dso 2>&1 | grep -v '^$\|^#' | head -6 | cut -c1-150
  done
}
declare -A fast late killed caps
for i in $(seq $N); do for a in base fix; do for cell in timed unpaced; do
  k="$a cl-$cell"; [ $cell = timed ] && p="unpaced 2" || p=""
  ${CL[$a]} /tmp/storm 48 $p >/tmp/o 2>/tmp/e </dev/null &
  d=$!; t=0
  if [ $i = 1 ] && [ $cell = timed ]; then sleep 0.5; echo "== $k run 1 profile at 0.5 s"; profile $d; fi
  lim=60; [ ${caps[$a]:-0} -lt $MAXH ] && lim=180
  while kill -0 $d 2>/dev/null && [ $t -lt $lim ]; do
    sleep 1; t=$((t+1))
    if [ $t = ${HT:-20} ] && [ $lim = 180 ] && kill -0 $d 2>/dev/null; then
      caps[$a]=$(( ${caps[$a]:-0} + 1 ))
      echo "== $k run $i alive at ${HT:-20} s (pid $d)"
      sample $d $t; sleep 3; t=$((t+3)); sample $d $t
      profile $d; t=$((t+4))
      lb=$(grep -m1 'libdynamorio.so' /proc/$d/maps | cut -d- -f1)
      sym=$(ls ${DRD[$a]}/lib64/release/libdynamorio.so.debug 2>/dev/null || echo ${DRD[$a]}/lib64/release/libdynamorio.so)
      t1=$SECONDS
      sudo timeout 120 gdb -q -batch -p $d -ex "add-symbol-file $sym -o 0x$lb-0x71000000" -ex 'thread apply all bt 16' 2>&1 \
        | grep '^#\|^Thread' | head -200
      t=$((t + SECONDS - t1)); sample $d $t
    fi
    { [ $t = 60 ] || [ $t = 120 ]; } && [ $lim = 180 ] && [ ${caps[$a]} -gt 0 ] && kill -0 $d 2>/dev/null && sample $d $t
  done
  if kill -0 $d 2>/dev/null; then
    [ $lim = 180 ] && sample $d $t
    kill -9 $d; wait $d 2>/dev/null; killed[$k]="${killed[$k]} $lim"; echo "== $k run $i: killed at $lim s $(head -c 200 /tmp/o | tr '\n' ' ')"
  else
    wait $d; rc=$?
    if [ $t -lt ${HT:-20} ]; then fast[$k]=$(( ${fast[$k]:-0} + 1 )); else late[$k]="${late[$k]} $t"; fi
    echo "== $k run $i: rc=$rc at ${t} s $(head -1 /tmp/o)"
  fi
done; done; done
for k in "base cl-timed" "fix cl-timed" "base cl-unpaced" "fix cl-unpaced"; do
  echo "RESULT $k: under 20 s ${fast[$k]:-0}; ended by itself later (s):${late[$k]:- none}; killed at (s):${killed[$k]:- none}"
done
