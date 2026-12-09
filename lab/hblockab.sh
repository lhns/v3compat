#!/bin/bash
# hblockab.sh N ARM=COMMIT...: lab/defer/hblock.c (a 48 handler spinning with the flood held back while main calls
# exit_group(3) or rewrites code at 1 s) under each fork commit and natively ("native=-"), client (cl-) and DynamoRIO
# alone (dr-), N rounds interleaved.  Cells (CELLS env): exit3, exit25, exitinf, flush25; qexit, qflush (lab/defer/qfill.c: the user's signal queue
# full under prlimit --sigpending=1000, then exit_group or a code rewrite).  Each run is killed at 40 s.
# RESULT arm cell: runs, end time median and max (ms), killed at 40 s, exit statuses.
cd "$(dirname "$0")/.." || exit 1
grep -m1 "model name" /proc/cpuinfo
N=$1; shift; declare -A DR CL; ARMS=""
gcc -O2 -pthread lab/defer/hblock.c -o /tmp/hblock || exit 1
gcc -O2 -pthread lab/defer/qfill.c -o /tmp/qfill || exit 1
for e in "$@"; do n=${e%%=*}; c=${e#*=}
  [ $n = native ] && { ARMS="$ARMS native"; continue; }
  git worktree add -q /tmp/$n HEAD && sed -i "s/^set(V3COMPAT_DR_COMMIT .*)/set(V3COMPAT_DR_COMMIT $c)/" /tmp/$n/cmake/FetchDynamoRIO.cmake
  { cmake -S /tmp/$n -B /tmp/$n/build && cmake --build /tmp/$n/build -j; } >/tmp/b-$n.log 2>&1 || { tail -20 /tmp/b-$n.log; echo "RESULT broken: $n build"; exit 1; }
  DR[$n]="$HOME/.cache/v3compat/dr-$c/bin64/drrun -no_enable_reset -no_ignore_syscalls --"; CL[$n]="/tmp/$n/build/inst/bin/v3compat-run --"
  ARMS="$ARMS $n"
done
declare -A cnt killed codes ms
CELLS=${CELLS:-exit25,exitinf,flush25}
for i in $(seq $N); do for a in $ARMS; do for w in cl dr; do for cell in ${CELLS//,/ }; do
  [ $a = native ] && [ $w = dr ] && continue
  case $cell in exit3) p="/tmp/hblock exit 3";; exit25) p="/tmp/hblock exit 25";; exitinf) p="/tmp/hblock exit -1";; flush25) p="/tmp/hblock flush 25";; qexit) p="prlimit --sigpending=1000 /tmp/qfill exit";; qflush) p="prlimit --sigpending=1000 /tmp/qfill flush";; esac
  if [ $a = native ]; then cmd="$p"; elif [ $w = cl ]; then cmd="${CL[$a]} $p"; else cmd="${DR[$a]} $p"; fi
  k="$a $w-$cell"; cnt[$k]=$(( ${cnt[$k]:-0} + 1 ))
  t0=$(date +%s%N); $cmd >/tmp/o.txt 2>/tmp/e.txt </dev/null & d=$!
  while kill -0 $d 2>/dev/null; do
    sleep 0.2; el=$(( ($(date +%s%N) - t0) / 1000000 ))
    [ $el -ge 40000 ] && { pkill -9 -x hblock; pkill -9 -x qfill; kill -9 $d 2>/dev/null; break; }
  done
  wait $d; rc=$?; el=$(( ($(date +%s%N) - t0) / 1000000 ))
  if [ $el -ge 40000 ]; then killed[$k]=$(( ${killed[$k]:-0} + 1 )); rc=killed; fi
  ms[$k]="${ms[$k]} $el"; codes[$k]="${codes[$k]} $rc"
  echo "== $k run $i: rc=$rc at $el ms: $(tr '\n' ' ' </tmp/o.txt | cut -c1-120) $(grep -v -e WARNING -e '^LAB' /tmp/e.txt | head -c 200 | tr '\n' ' ')"
  # Lab fork counters (diag-c-cnt): backlog releases by nudge, suspends that followed one, the busiest thread.
  grep -q '^LAB' /tmp/e.txt && echo "   LABR $(grep -c '^LABR' /tmp/e.txt) LABS $(grep -c '^LABS' /tmp/e.txt); first LABR: $(grep -m1 '^LABR' /tmp/e.txt); last LABS: $(grep '^LABS' /tmp/e.txt | tail -1); busiest: $(grep -h '^LAB[PZ]' /tmp/e.txt | sort -t= -k4 -n | tail -1)"
done; done; done; done
med() { tr ' ' '\n' | grep . | sort -n | awk '{a[NR]=$1} END{if (NR) print a[int((NR+1)/2)]; else print "-"}'; }
for k in "${!cnt[@]}"; do
  echo "RESULT $k: ${cnt[$k]} runs; ms med $(echo ${ms[$k]} | med) max $(echo ${ms[$k]} | tr ' ' '\n' | sort -n | tail -1); killed at 40 s ${killed[$k]:-0}; statuses:$(echo ${codes[$k]} | tr ' ' '\n' | sort | uniq -c | awk '{printf " %sx%s", $2, $1}')"
done | sort
