#!/bin/bash
# vsih.sh N MODE HOW: test/vfork_sigign.c MODE HOW (40 children a run) N times per arm of lab/arms.sh, interleaved. A run
# alive after 60 s is a hang: the process tree, each thread's state, kernel and DR-aware user stacks (lab/procdump.py)
# are kept for the first three per arm. Per arm: bad runs and hangs.
grep -m1 "model name" /proc/cpuinfo
N=${1:-50}; MODE=${2:-ign}; HOW=${3:-clone3}
source lab/arms.sh
gcc -O2 -pthread test/vfork_sigign.c -o /tmp/vsi || exit 1
mkdir -p lab-out/hang; declare -A bad hangs runs dumps
for i in $(seq $N); do for arm in $ARMS; do
  runs[$arm]=$(( ${runs[$arm]:-0} + 1 ))
  setsid bash -c "exec ${RUN[$arm]} /tmp/vsi 40 $MODE $HOW" >/tmp/vsi.out 2>/tmp/vsi.err </dev/null &
  pid=$!; t=0
  while kill -0 $pid 2>/dev/null && [ $t -lt 600 ]; do sleep 0.1; t=$((t+1)); done
  if kill -0 $pid 2>/dev/null; then
    rc=hang; hangs[$arm]=$(( ${hangs[$arm]:-0} + 1 )); n=${dumps[$arm]:-0}
    if [ $n -lt 3 ]; then
      dumps[$arm]=$((n + 1)); f=lab-out/hang/$arm.$((n + 1)).txt
      { echo "== session"; ps -s $pid -o pid,ppid,stat,wchan:32,cmd
        for p in $(pgrep -s $pid); do
          echo "== process $p"; ps -L -o pid,lwp,stat,wchan:32,comm -p $p; grep -E "Sig(Pnd|Blk|Ign|Cgt)|ShdPnd" /proc/$p/status
          for tk in /proc/$p/task/*; do echo "== kstack ${tk##*/}"; grep -E "SigPnd|SigBlk" $tk/status; sudo cat $tk/stack 2>/dev/null | head -8; done
          sudo DRDBG=${DBG[$arm]} python3 lab/procdump.py $p
        done
        # The vfork children: their pc while the storm goes on, then whether they end once the sender stops.
        for c in $(pgrep -P $pid); do echo "== child $c pc"; sudo python3 lab/rip.py $c ${DBG[$arm]}; done
        kill -STOP $pid; sleep 2
        for c in $(pgrep -P $pid); do echo "== child $c still there 2 s after the sender stopped"; sudo python3 lab/rip.py $c ${DBG[$arm]}; done
        [ -z "$(pgrep -P $pid)" ] && echo "== children gone once the sender stopped"
        kill -CONT $pid
        echo "== out"; cat /tmp/vsi.out; echo "== err"; head -c 3000 /tmp/vsi.err; } > $f 2>&1
    fi
    pkill -9 -s $pid; wait $pid 2>/dev/null
  else
    wait $pid; rc=$?
  fi
  if [ "$rc" != 0 ] || [ "$(tail -1 /tmp/vsi.out)" != PASS ]; then bad[$arm]=$(( ${bad[$arm]:-0} + 1 )); echo "BAD $arm run $i rc=$rc $(tail -2 /tmp/vsi.out | tr '\n' ' ')"; fi
done; done
for a in $ARMS; do echo "RESULT vsih $MODE-$HOW $a: ${bad[$a]:-0} of ${runs[$a]} bad (hang ${hangs[$a]:-0})"; done
