#!/bin/bash
# jspawn.sh N: Java starting /bin/true from 4 threads (lab/Spawn.java) under a SIGTERM storm to its process group, N
# rounds, the arms of $JS_ARMS interleaved. An arm is RUNNER[.MODE[.OPT]]. RUNNER: native, client (this branch), null
# (DynamoRIO with the empty client), dr (DynamoRIO alone), both with the launcher's DynamoRIO options. MODE: storm
# (default: 200 SIGTERMs 0.5-3 s in; natively the JVM runs its shutdown and exits 143), nostorm (3 s of spawning, no
# signal, 0), nostorm1 (the same from one thread), idle (threads sleep instead of spawning, storm, 143), trap (SIGTERM
# handled, a SIGTERM every 2 ms from Spawn's "ready" for 10 s of spawning, 0), trapp (the same to the JVM only, not
# its children), c (test/spawn_mt 4 3, the C control: posix_spawn from 4 threads, no JVM, 0), cc (the same with code
# churn, spawn_mt 4 3 churn), ct (spawn_mt 4 10 trap under trap's storm), cp (the same with pipe: each child's pipe
# read to EOF, as Java's launcher does), ch (spawn_mt 0 3 churn: the code churn, no spawning), sr
# (test/sig_restart 20: what an interrupted read returns, restarted or EINTR), sc (test/sig_chld: SIGCHLD's
# flags), si (test/sig_ign), stc (test/sig_stopcont), nst (test/sig_nested 50). OPT: fork or vfork (Process.launchMechanism), xint (-Xint), tier1
# (-XX:TieredStopAtLevel=1). RESULT sums the spawns and spawn errors Spawn reports ("done N errors E"). A run alive 90 s
# after the storm began is a hang. Kept for the first runs per arm: a hang's session, kernel and DR-aware stacks
# (lab/procdump.py), a SIGQUIT thread dump, then gdb's thread states; a crash's hs_err, stderr and gdb on its core (the
# first core per arm compressed).
grep -m1 "model name" /proc/cpuinfo
N=${1:-30}; ARMS=${JS_ARMS:-native client null dr}; ROOT=$PWD
sudo apt-get install -y -qq elfutils >/dev/null 2>&1
DR=$HOME/.cache/v3compat/dr-$(sed -n 's/^set(V3COMPAT_DR_COMMIT \([0-9a-f]*\))/\1/p' cmake/FetchDynamoRIO.cmake)
case " $ARMS" in *" null"*) cmake -S lab/nullclient -B /tmp/null -DDynamoRIO_DIR=$DR/cmake >/dev/null && cmake --build /tmp/null >/dev/null || exit 1;; esac
DROPT="-no_enable_reset -disable_traces -no_ignore_syscalls $JS_DROPT"
declare -A RUN=([native]="" [client]="$ROOT/build/inst/bin/v3compat-run --"
  [null]="$DR/bin64/drrun $DROPT -c /tmp/null/libnull.so --" [dr]="$DR/bin64/drrun $DROPT --")
# JS_EXTRA: NAME=COMMIT ...: a runner NAME, DynamoRIO alone on that fork commit (built here through a worktree), and
# NAMEc, the client and launcher on it, and NAMEn, DynamoRIO alone not following children (-no_follow_children).
for e in $JS_EXTRA; do
  x=${e%%=*}; c=${e#*=}
  git worktree add -q /tmp/$x HEAD && sed -i "s/^set(V3COMPAT_DR_COMMIT .*)/set(V3COMPAT_DR_COMMIT $c)/" /tmp/$x/cmake/FetchDynamoRIO.cmake
  cmake -S /tmp/$x -B /tmp/$x/build >/dev/null && cmake --build /tmp/$x/build -j >/dev/null || { echo "$x failed to build"; exit 1; }
  RUN[$x]="$HOME/.cache/v3compat/dr-$c/bin64/drrun $DROPT --"
  RUN[${x}c]="/tmp/$x/build/inst/bin/v3compat-run --"
  RUN[${x}n]="$HOME/.cache/v3compat/dr-$c/bin64/drrun $DROPT -no_follow_children --"
  RUN[${x}i]="$HOME/.cache/v3compat/dr-$c/bin64/drrun -no_enable_reset -disable_traces --" # DynamoRIO's default: ignorable syscalls inline
done
# JS_DEBUG: NAME=COMMIT ...: a runner NAME, DynamoRIO alone on a debug build of that fork commit (asserts and lock
# ranks checked); a run that prints a debug check failure is bad ("assert").
for e in $JS_DEBUG; do
  x=${e%%=*}; c=${e#*=}
  git clone -q --filter=blob:none https://github.com/lhns/dynamorio /tmp/src-$x && git -C /tmp/src-$x checkout -q $c && git -C /tmp/src-$x submodule update -q --init --depth 1
  cmake -S /tmp/src-$x -B /tmp/dbg-$x -DDEBUG=ON -DBUILD_TESTS=OFF -DBUILD_DOCS=OFF -DBUILD_SAMPLES=OFF -DBUILD_CLIENTS=OFF >/dev/null && cmake --build /tmp/dbg-$x -j >/dev/null || { echo "$x failed to build"; exit 1; }
  RUN[$x]="/tmp/dbg-$x/bin64/drrun -debug $DROPT --"
done
declare -A DBG=([native]=- [client]=$DR/lib64/release/libdynamorio.so.debug [null]=$DR/lib64/release/libdynamorio.so.debug
  [dr]=$DR/lib64/release/libdynamorio.so.debug)
for e in $JS_EXTRA; do DBG[${e%%=*}]=$HOME/.cache/v3compat/dr-${e#*=}/lib64/release/libdynamorio.so.debug; done
CD=/tmp/jscore; mkdir -p $CD /tmp/jt lab-out/hang lab-out/err && javac -d /tmp/jt lab/Spawn.java || exit 1
sudo sysctl -q kernel.core_pattern="$CD/core.%p"
J="java -XX:UseAVX=2 -XX:+UnlockDiagnosticVMOptions -XX:+SafepointTimeout -XX:SafepointTimeoutDelay=10000 -cp /tmp/jt"
declare -A OPT=([fork]=-Djdk.lang.Process.launchMechanism=FORK [vfork]=-Djdk.lang.Process.launchMechanism=VFORK [xint]=-Xint [tier1]=-XX:TieredStopAtLevel=1)
JAVA=$(readlink -f $(command -v java))
declare -A bad runs hangs codes dumps cores spawns errs kills rer
sudo dmesg -C
for i in $(seq $N); do for arm in $ARMS; do
  k=$arm; runs[$k]=$(( ${runs[$k]:-0} + 1 ))
  IFS=. read -r r mode o <<< "$arm"; mode=${mode:-storm}
  case $mode in storm) args="4 30"; want=143;; nostorm) args="4 3"; want=0;; idle) args="4 30 idle"; want=143;;
    nostorm1) args="1 3"; want=0;; trap|trapp) args="4 10 trap"; want=0;; c|cc|ct|cp|ch|sr|sc|si|sif|stc|nst|nsr|ssh|sshp|ssw|sswp|sus|sup|sdm|sd[1-8]|sp[1-6]|hld|win|sl[rfenwm]|spl|ro|ron|pl|plc|pl2|plc2) want=0;; *) echo "unknown mode $mode"; exit 1;; esac
  cmd="$J ${o:+${OPT[$o]}} Spawn $args"; case $mode in c) cmd="$ROOT/build/test/spawn_mt 4 3";; cc) cmd="$ROOT/build/test/spawn_mt 4 3 churn";;
    ct) cmd="$ROOT/build/test/spawn_mt 4 10 trap";; cp) cmd="$ROOT/build/test/spawn_mt 4 10 trap pipe";;
    ch) cmd="$ROOT/build/test/spawn_mt 0 3 churn";; sr) cmd="$ROOT/build/test/sig_restart 20";;
    sc) cmd="$ROOT/build/test/sig_chld";; si) cmd="$ROOT/build/test/sig_ign";;
    stc) cmd="$ROOT/build/test/sig_stopcont";; nst) cmd="$ROOT/build/test/sig_nested 50";;
    ssh) cmd="$ROOT/build/test/suspend_sig_dbg handler 48 burst";; sshp) cmd="$ROOT/build/test/suspend_sig_dbg handler 48";;
    ssw) cmd="$ROOT/build/test/suspend_sig_dbg wait 48 burst";; sswp) cmd="$ROOT/build/test/suspend_sig_dbg wait 48";;
    sus) cmd="$ROOT/build/test/sig_suspend sigsuspend";; sup) cmd="$ROOT/build/test/sig_suspend ppoll";;
    sdm) cmd="$ROOT/build/test/sig_daemon sigwaitinfo proc 1";;
    sd1) cmd="$ROOT/build/test/sig_daemon sigwaitinfo proc 5";; sd2) cmd="$ROOT/build/test/sig_daemon sigwaitinfo thread 5";;
    sd3) cmd="$ROOT/build/test/sig_daemon sigtimedwait proc 5";; sd4) cmd="$ROOT/build/test/sig_daemon sigtimedwait thread 5";;
    sd5) cmd="$ROOT/build/test/sig_daemon sigwait proc 5";; sd6) cmd="$ROOT/build/test/sig_daemon sigwait thread 5";;
    sd7) cmd="$ROOT/build/test/sig_daemon signalfd proc 5";; sd8) cmd="$ROOT/build/test/sig_daemon signalfd thread 5";;
    sp1) cmd="$ROOT/build/test/suspend_sig handler 48";; sp2) cmd="$ROOT/build/test/suspend_sig handler 48 burst";;
    sp3) cmd="$ROOT/build/test/suspend_sig wait 48";; sp4) cmd="$ROOT/build/test/suspend_sig wait 48 burst";;
    spl) cmd="$ROOT/build/test/suspend_sig handler 48 linger";; ro) cmd="$ROOT/build/test/reroute_once";; ron) cmd="$ROOT/build/test/reroute_once 10 nowait";;
    pl) cmd="$ROOT/build/test/sig_pile 48 32";; plc) cmd="$ROOT/build/test/sig_pile 40 32";;
    pl2) cmd="$ROOT/build/test/sig_pile 48 200 hold";; plc2) cmd="$ROOT/build/test/sig_pile 40 200 hold";;
    sp5) cmd="$ROOT/build/test/suspend_sig ign 48";; sp6) cmd="$ROOT/build/test/suspend_sig ign 48 burst";;
    win) cmd="$ROOT/build/test/syswin app /tmp/syswin.shm nodefer";;
    slr) cmd="$ROOT/build/test/sig_late read 300";; slf) cmd="$ROOT/build/test/sig_late futex 300";; sle) cmd="$ROOT/build/test/sig_late epoll 300";;
    sln) cmd="$ROOT/build/test/sig_late nanosleep 300";; slw) cmd="$ROOT/build/test/sig_late wait4 300";; slm) cmd="$ROOT/build/test/sig_late mmap 300";;
    sif) cmd="$ROOT/build/test/sig_ign signalfd";; hld) cmd="$ROOT/build/test/sig_hold";; nsr) cmd="$ROOT/build/test/sig_nested_reroute";; esac
  rm -f $CD/core.* /tmp/syswin.shm; d=$(mktemp -d); cd $d
  setsid bash -c "ulimit -c unlimited; exec ${RUN[$r]} $cmd" >$d/out 2>$d/err </dev/null &
  pid=$!
  cd $ROOT
  case $mode in
  storm|idle) sleep $(awk "BEGIN{srand($RANDOM); printf \"%.2f\", 0.5 + rand() * 2.5}")
    for s in $(seq 200); do kill -TERM -- -$pid 2>/dev/null || break; sleep 0.001; done ;;
  win) # the sender runs natively (a sender under DynamoRIO is too slow to hit the window): 3 x 1500 signals, each sleeper's in a row
    e=$((SECONDS + 60)); until [ -e /tmp/syswin.shm ] || ! kill -0 $pid 2>/dev/null || [ $SECONDS -ge $e ]; do sleep 0.1; done
    apid=$(pgrep -s $pid -x syswin | head -1)
    SW_D=${SW_D:-40} timeout 250 $ROOT/build/test/syswin send $apid /tmp/syswin.shm 1500 | sed "s/^/$arm.$i /" ;;
  trap|trapp|ct|cp) e=$((SECONDS + 60)); until grep -q ready $d/out || ! kill -0 $pid 2>/dev/null || [ $SECONDS -ge $e ]; do sleep 0.1; done
    to=-$pid; [ $mode = trapp ] && to=$pid
    e=$((SECONDS + 20)); while kill -0 $pid 2>/dev/null && [ $SECONDS -lt $e ]; do kill -TERM -- $to 2>/dev/null; sleep 0.002; done ;;
  esac
  t=0; while kill -0 $pid 2>/dev/null && [ $t -lt ${JS_HANG:-450} ]; do sleep 0.2; t=$((t + 1)); done
  if kill -0 $pid 2>/dev/null; then
    rc=hang; hangs[$k]=$(( ${hangs[$k]:-0} + 1 )); n=${dumps[$k]:-0}
    if [ $n -lt 3 ]; then
      dumps[$k]=$((n + 1)); f=lab-out/hang/$arm.$i.txt
      { echo "== session"; ps -s $pid -o pid,ppid,stat,wchan:32,cmd
        for p in $(pgrep -s $pid); do
          echo "== process $p"; ps -L -o pid,lwp,stat,wchan:32,comm -p $p
          for tk in /proc/$p/task/*; do echo "== kstack ${tk##*/} $(cat $tk/comm 2>/dev/null) $(cat $tk/syscall 2>/dev/null | cut -d' ' -f1,9)"; grep -E '^(SigBlk|SigPnd|ShdPnd|State)' $tk/status | tr '
' ' '; echo; sudo cat $tk/wchan 2>/dev/null; echo; sudo cat $tk/stack 2>/dev/null | head -8; done
          sudo timeout -k 10 120 env DRDBG=${DBG[$r]} python3 lab/procdump.py $p
          [ -n "${DBG[$r]}" ] && sudo timeout -k 10 110 python3 lab/drgdb.py $p ${DBG[$r]}
        done
        echo "== stdout before SIGQUIT"; cat $d/out
        kill -QUIT $pid; sleep 5; echo "== stdout after SIGQUIT"; cat $d/out
        echo "== gdb"; sudo timeout -k 10 60 gdb -q -batch -p $pid -ex 'info threads' -ex 'thread apply all bt 12' 2>&1 | head -1500
        cp $d/err $f.err; } > $f 2>&1
    fi
    kill -9 -- -$pid 2>/dev/null; wait $pid 2>/dev/null
  else
    wait $pid; rc=$?
  fi
  grep -aq "debug check failure" $d/err && rc=assert
  n=$(sed -n 's/^done \([0-9]*\).*/\1/p; s/^spawned \([0-9]*\).*/\1/p' $d/out | head -1); spawns[$k]=$(( ${spawns[$k]:-0} + ${n:-0} ))
  n=$(sed -n 's/^done [0-9]* errors \([0-9]*\).*/\1/p' $d/out | head -1); errs[$k]=$(( ${errs[$k]:-0} + ${n:-0} ))
  n=$(sed -n 's/^signals [0-9]* killed \([0-9]*\).*/\1/p' $d/out | head -1); kills[$k]=$(( ${kills[$k]:-0} + ${n:-0} ))
  hs=$(ls $d/hs_err_pid*.log 2>/dev/null | head -1); c=$(ls $CD/core.* 2>/dev/null | head -1)
  if [ "$rc" != $want ] || [ -n "$hs" ]; then
    bad[$k]=$(( ${bad[$k]:-0} + 1 )); codes[$k]="${codes[$k]} $rc${hs:+/hs_err}${c:+/core}"
    echo "BAD $k run $i rc=$rc ${hs:+hs_err} ${c:+core} $(head -c 300 $d/err | tr '\n' ' ')"
    [ -n "$hs" ] && cp $hs lab-out/err/$arm.$i.hs_err
    tail -c 20000 $d/out > lab-out/err/$arm.$i.out; tail -c 20000 $d/err > lab-out/err/$arm.$i.err
    if [ -n "$c" ]; then
      sudo chmod a+r $c
      timeout -k 10 120 gdb -q -batch -c $c $JAVA -ex 'p $_siginfo' -ex 'info registers' -ex 'x/24i $pc-48' -ex 'info threads' \
        -ex 'thread apply all bt 8' > lab-out/err/$arm.$i.core.txt 2>&1
      if [ -z "${cores[$k]}" ]; then cores[$k]=1; zstd -q -T0 -3 $c -o lab-out/err/$arm.$i.core.zst; fi
    fi
  fi
  # Lab-only fork prints (@@ lines), from every run: the first 40 of each, and of a bad run its last 300.
  grep -a '^count\|FAIL' $d/out | sed "s/^/$arm.$i /"
  n=$(awk '/Signals rerouted :/ {print $NF; exit}' $d/err); rer[$k]=$(( ${rer[$k]:-0} + ${n:-0} ))
  grep -a '^@@' $d/err | head -40 | sed "s/^/$arm.$i rc=$rc /" >> lab-out/at.txt
  [ "$rc" != "$want" ] && grep -a '^@@' $d/err | tail -600 | sed "s/^/$arm.$i rc=$rc tail /" >> lab-out/at.txt
  pkill -9 -s $pid 2>/dev/null; sudo rm -f $CD/core.*; rm -rf $d
done; done
for k in "${!runs[@]}"; do echo "RESULT jspawn $k: ${bad[$k]:-0} of ${runs[$k]} bad (hang ${hangs[$k]:-0}; spawns ${spawns[$k]:-0}; spawn errors ${errs[$k]:-0}; children killed ${kills[$k]:-0}; rerouted ${rer[$k]:-0}; codes:${codes[$k]})"; done | sort
echo "RESULT dmesg overflowed sigaltstack: $(sudo dmesg | grep -c "overflowed sigaltstack")"; sudo dmesg | grep -i "sigaltstack\|segfault" | tail -20
