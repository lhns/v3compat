#!/bin/bash
# jspawn.sh N: Java starting /bin/true from 4 threads (lab/Spawn.java) under a SIGTERM storm to its process group, N
# rounds, the arms of $JS_ARMS interleaved. An arm is RUNNER[.MODE[.OPT]]. RUNNER: native, client (this branch), null
# (DynamoRIO with the empty client), dr (DynamoRIO alone), both with the launcher's DynamoRIO options. MODE: storm
# (default: 200 SIGTERMs 0.5-3 s in; natively the JVM runs its shutdown and exits 143), nostorm (3 s of spawning, no
# signal, 0), idle (threads sleep instead of spawning, storm, 143), trap (SIGTERM handled, a SIGTERM every 2 ms for
# 10 s of spawning, 0). OPT: fork or vfork (Process.launchMechanism), xint (-Xint). A run alive 90 s after the storm
# began is a hang. Kept for the first runs per arm: a hang's session, kernel and DR-aware stacks (lab/procdump.py),
# a SIGQUIT thread dump, then gdb's thread states; a crash's hs_err, stderr and gdb on its core (the first core per
# arm compressed).
grep -m1 "model name" /proc/cpuinfo
N=${1:-30}; ARMS=${JS_ARMS:-native client null dr}; ROOT=$PWD
sudo apt-get install -y -qq elfutils >/dev/null 2>&1
DR=$HOME/.cache/v3compat/dr-$(sed -n 's/^set(V3COMPAT_DR_COMMIT \([0-9a-f]*\))/\1/p' cmake/FetchDynamoRIO.cmake)
cmake -S lab/nullclient -B /tmp/null -DDynamoRIO_DIR=$DR/cmake >/dev/null && cmake --build /tmp/null >/dev/null || exit 1
DROPT="-no_enable_reset -disable_traces -no_ignore_syscalls"
declare -A RUN=([native]="" [client]="$ROOT/build/inst/bin/v3compat-run --"
  [null]="$DR/bin64/drrun $DROPT -c /tmp/null/libnull.so --" [dr]="$DR/bin64/drrun $DROPT --")
declare -A DBG=([native]=- [client]=$DR/lib64/release/libdynamorio.so.debug [null]=$DR/lib64/release/libdynamorio.so.debug
  [dr]=$DR/lib64/release/libdynamorio.so.debug)
CD=/tmp/jscore; mkdir -p $CD /tmp/jt lab-out/hang lab-out/err && javac -d /tmp/jt lab/Spawn.java || exit 1
sudo sysctl -q kernel.core_pattern="$CD/core.%p"
J="java -XX:UseAVX=2 -XX:+UnlockDiagnosticVMOptions -XX:+SafepointTimeout -XX:SafepointTimeoutDelay=10000 -cp /tmp/jt"
declare -A OPT=([fork]=-Djdk.lang.Process.launchMechanism=FORK [vfork]=-Djdk.lang.Process.launchMechanism=VFORK [xint]=-Xint)
JAVA=$(readlink -f $(command -v java))
declare -A bad runs hangs codes dumps cores
for i in $(seq $N); do for arm in $ARMS; do
  k=$arm; runs[$k]=$(( ${runs[$k]:-0} + 1 ))
  IFS=. read -r r mode o <<< "$arm"; mode=${mode:-storm}
  case $mode in storm) args="4 30"; want=143;; nostorm) args="4 3"; want=0;; idle) args="4 30 idle"; want=143;;
    trap) args="4 10 trap"; want=0;; *) echo "unknown mode $mode"; exit 1;; esac
  rm -f $CD/core.*; d=$(mktemp -d); cd $d
  setsid bash -c "ulimit -c unlimited; exec ${RUN[$r]} $J ${o:+${OPT[$o]}} Spawn $args" >$d/out 2>$d/err </dev/null &
  pid=$!
  cd $ROOT
  case $mode in
  storm|idle) sleep $(awk "BEGIN{srand($RANDOM); printf \"%.2f\", 0.5 + rand() * 2.5}")
    for s in $(seq 200); do kill -TERM -- -$pid 2>/dev/null || break; sleep 0.001; done ;;
  trap) sleep 1; e=$((SECONDS + 20)); while kill -0 $pid 2>/dev/null && [ $SECONDS -lt $e ]; do kill -TERM -- -$pid 2>/dev/null; sleep 0.002; done ;;
  esac
  t=0; while kill -0 $pid 2>/dev/null && [ $t -lt 450 ]; do sleep 0.2; t=$((t + 1)); done
  if kill -0 $pid 2>/dev/null; then
    rc=hang; hangs[$k]=$(( ${hangs[$k]:-0} + 1 )); n=${dumps[$k]:-0}
    if [ $n -lt 3 ]; then
      dumps[$k]=$((n + 1)); f=lab-out/hang/$arm.$i.txt
      { echo "== session"; ps -s $pid -o pid,ppid,stat,wchan:32,cmd
        for p in $(pgrep -s $pid); do
          echo "== process $p"; ps -L -o pid,lwp,stat,wchan:32,comm -p $p
          for tk in /proc/$p/task/*; do echo "== kstack ${tk##*/} $(cat $tk/comm 2>/dev/null) $(cat $tk/syscall 2>/dev/null | cut -d' ' -f1,9)"; sudo cat $tk/stack 2>/dev/null | head -8; done
          sudo DRDBG=${DBG[$r]} python3 lab/procdump.py $p
        done
        echo "== stdout before SIGQUIT"; cat $d/out
        kill -QUIT $pid; sleep 5; echo "== stdout after SIGQUIT"; cat $d/out
        echo "== gdb"; sudo timeout 120 gdb -q -batch -p $pid -ex 'info threads' -ex 'thread apply all bt 12' 2>&1 | head -1500
        cp $d/err $f.err; } > $f 2>&1
    fi
    kill -9 -- -$pid 2>/dev/null; wait $pid 2>/dev/null
  else
    wait $pid; rc=$?
  fi
  hs=$(ls $d/hs_err_pid*.log 2>/dev/null | head -1); c=$(ls $CD/core.* 2>/dev/null | head -1)
  if [ "$rc" != $want ] || [ -n "$hs" ]; then
    bad[$k]=$(( ${bad[$k]:-0} + 1 )); codes[$k]="${codes[$k]} $rc${hs:+/hs_err}${c:+/core}"
    echo "BAD $k run $i rc=$rc ${hs:+hs_err} ${c:+core} $(head -c 300 $d/err | tr '\n' ' ')"
    [ -n "$hs" ] && cp $hs lab-out/err/$arm.$i.hs_err
    tail -c 20000 $d/out > lab-out/err/$arm.$i.out; tail -c 20000 $d/err > lab-out/err/$arm.$i.err
    if [ -n "$c" ]; then
      sudo chmod a+r $c
      gdb -q -batch -c $c $JAVA -ex 'p $_siginfo' -ex 'info registers' -ex 'x/24i $pc-48' -ex 'info threads' \
        -ex 'thread apply all bt 8' > lab-out/err/$arm.$i.core.txt 2>&1
      if [ -z "${cores[$k]}" ]; then cores[$k]=1; zstd -q -T0 -3 $c -o lab-out/err/$arm.$i.core.zst; fi
    fi
  fi
  pkill -9 -s $pid 2>/dev/null; sudo rm -f $CD/core.*; rm -rf $d
done; done
for k in "${!runs[@]}"; do echo "RESULT jspawn $k: ${bad[$k]:-0} of ${runs[$k]} bad (hang ${hangs[$k]:-0}; codes:${codes[$k]})"; done | sort
