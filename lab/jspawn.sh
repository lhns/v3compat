#!/bin/bash
# jspawn.sh N: Java starting /bin/true from 4 threads (lab/Spawn.java, posix_spawn) under a SIGTERM storm to its process
# group, per arm of lab/arms.sh, interleaved. Natively the JVM runs its shutdown and exits 143. A run alive 90 s after
# the storm began is a hang: the session's processes, every thread's name, wchan, kernel stack and DR-aware user stack
# (lab/procdump.py), then a SIGQUIT thread dump of the JVM, are kept for the first three per arm.
grep -m1 "model name" /proc/cpuinfo
N=${1:-30}
source lab/arms.sh; ROOT=$PWD
mkdir -p /tmp/jt lab-out/hang lab-out/err && javac -d /tmp/jt lab/Spawn.java || exit 1
J="java -XX:UseAVX=2 -XX:+UnlockDiagnosticVMOptions -XX:+SafepointTimeout -XX:SafepointTimeoutDelay=10000 -cp /tmp/jt Spawn 4 30"
declare -A bad runs hangs codes dumps
for i in $(seq $N); do for arm in $ARMS; do
  k=$arm; runs[$k]=$(( ${runs[$k]:-0} + 1 ))
  d=$(mktemp -d); cd $d
  setsid bash -c "exec ${RUN[$arm]} $J" >$d/out 2>$d/err </dev/null &
  pid=$!
  cd $ROOT
  sleep $(awk "BEGIN{srand($RANDOM); printf \"%.2f\", 0.5 + rand() * 2.5}")
  for s in $(seq 200); do kill -TERM -- -$pid 2>/dev/null || break; sleep 0.001; done
  t=0; while kill -0 $pid 2>/dev/null && [ $t -lt 450 ]; do sleep 0.2; t=$((t + 1)); done
  if kill -0 $pid 2>/dev/null; then
    rc=hang; hangs[$k]=$(( ${hangs[$k]:-0} + 1 )); n=${dumps[$k]:-0}
    if [ $n -lt 3 ]; then
      dumps[$k]=$((n + 1)); f=lab-out/hang/$arm.$((n + 1)).txt
      { echo "== session"; ps -s $pid -o pid,ppid,stat,wchan:32,cmd
        for p in $(pgrep -s $pid); do
          echo "== process $p"; ps -L -o pid,lwp,stat,wchan:32,comm -p $p
          for tk in /proc/$p/task/*; do echo "== kstack ${tk##*/} $(cat $tk/comm 2>/dev/null)"; sudo cat $tk/stack 2>/dev/null | head -8; done
          sudo DRDBG=${DBG[$arm]} python3 lab/procdump.py $p
        done
        kill -QUIT $pid; sleep 5; echo "== SIGQUIT dump"; cat $d/out
        cp $d/err $f.err; } > $f 2>&1
    fi
    kill -9 -- -$pid 2>/dev/null; wait $pid 2>/dev/null
  else
    wait $pid; rc=$?
  fi
  hs=$(ls $d/hs_err_pid*.log 2>/dev/null | head -1)
  if [ "$rc" != 143 ] || [ -n "$hs" ]; then
    bad[$k]=$(( ${bad[$k]:-0} + 1 )); codes[$k]="${codes[$k]} $rc${hs:+/hs_err}"
    echo "BAD $k run $i rc=$rc ${hs:+hs_err} $(head -c 300 $d/err | tr '\n' ' ')"
    [ -n "$hs" ] && cp $hs lab-out/err/$arm.$i.hs_err
  fi
  pkill -9 -s $pid 2>/dev/null; rm -rf $d
done; done
for k in "${!runs[@]}"; do echo "RESULT jspawn $k: ${bad[$k]:-0} of ${runs[$k]} bad (hang ${hangs[$k]:-0}; codes:${codes[$k]})"; done | sort
