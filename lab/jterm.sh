#!/bin/bash
# jterm.sh N: Java under SIGTERM storms, per arm of lab/arms.sh, interleaved. Each run
# starts a workload in its own process group, waits a random 0.5-3 s, then sends SIGTERM to the whole group every
# millisecond (200 times). Natively the JVM runs its shutdown and exits 143. Workloads: bench (Bench.java's kernels),
# spawn and spawnvf (lab/Spawn.java starting /bin/true through posix_spawn, or vfork). A run is bad if its status is not
# 143 or it left an hs_err file; hs_err files and stderr of the first bad runs are kept.
grep -m1 "model name" /proc/cpuinfo
N=${1:-8}
source lab/arms.sh; ROOT=$PWD
mkdir -p /tmp/jt lab-out/err && javac -d /tmp/jt lab/Spawn.java || exit 1
J="java -XX:UseAVX=2"
declare -A W=([bench]="$J -cp /tmp/bench/classes Bench 60 1" [spawn]="$J -cp /tmp/jt Spawn 4 30"
  [spawnvf]="$J -Djdk.lang.Process.launchMechanism=VFORK -cp /tmp/jt Spawn 4 30")
declare -A bad runs codes kept
for i in $(seq $N); do for w in bench spawn spawnvf; do for arm in $ARMS; do
  k="$w $arm"; runs[$k]=$(( ${runs[$k]:-0} + 1 ))
  d=$(mktemp -d); cd $d
  setsid bash -c "exec ${RUN[$arm]} ${W[$w]}" >$d/out 2>$d/err </dev/null &
  pid=$!
  sleep $(awk "BEGIN{srand($RANDOM); printf \"%.2f\", 0.5 + rand() * 2.5}")
  for s in $(seq 200); do kill -TERM -- -$pid 2>/dev/null || break; sleep 0.001; done
  ( sleep 100; [ -d /proc/$pid ] && { for t in $(pgrep -s $pid); do sudo DRDBG=${DBG[$arm]} python3 $ROOT/lab/procdump.py $t; done > $d/hang.txt 2>&1; }
    sleep 20; kill -9 -- -$pid 2>/dev/null ) & wd=$!
  wait $pid; rc=$?
  kill $wd 2>/dev/null; wait $wd 2>/dev/null
  cd - >/dev/null
  hs=$(ls $d/hs_err_pid*.log 2>/dev/null | head -1)
  if [ $rc != 143 ] || [ -n "$hs" ]; then
    bad[$k]=$(( ${bad[$k]:-0} + 1 )); codes[$k]="${codes[$k]} $rc${hs:+/hs_err}"
    echo "BAD $k run $i rc=$rc ${hs:+hs_err} $(head -c 300 $d/err | tr '\n' ' ')"
    n=${kept[$k]:-0}
    if [ $n -lt 3 ]; then kept[$k]=$((n + 1)); cp $d/err "lab-out/err/$w.$arm.$((n + 1)).err"; [ -n "$hs" ] && cp $hs "lab-out/err/$w.$arm.$((n + 1)).hs_err"; [ -s $d/hang.txt ] && cp $d/hang.txt "lab-out/err/$w.$arm.$((n + 1)).hang"; fi
  fi
  pkill -9 -s $pid 2>/dev/null; rm -rf $d
done; done; done
for k in "${!runs[@]}"; do echo "RESULT jterm $k: ${bad[$k]:-0} of ${runs[$k]} bad (codes:${codes[$k]})"; done | sort
