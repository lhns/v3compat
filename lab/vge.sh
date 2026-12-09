#!/bin/bash
# vge.sh RUNS: test/vfork_group_end.sh's cases (5 rounds of 6 = one ctest run), RUNS ctest runs under the client and
# natively, interleaved per round. Each bad case keeps its stdout, stderr (TE_STAMP with VGE_STAMP=1) and status; a group_end left
# running 2 s after its process ended gets a dump of every thread (kernel and DynamoRIO stack) before the kill.
grep -m1 "model name" /proc/cpuinfo
ulimit -c 0; sudo sysctl -q kernel.core_pattern=core
RUN="build/inst/bin/v3compat-run"; T=build/test/group_end; N=$1; ARMS=${2:-client native}
export DR_DEBUG=$HOME/.cache/v3compat/dr-$(grep -o '[0-9a-f]\{40\}' cmake/FetchDynamoRIO.cmake | head -1)/lib64/release/libdynamorio.so.debug
ls -l "$DR_DEBUG"
mkdir -p lab-out/bad
dump() { # dump FILE: every group_end process
  for p in $(pgrep -x group_end); do
    echo "=== pid $p"; ps -o pid,ppid,pgid,stat,etimes,wchan:32,cmd -p $p
    grep -E '^(State|Tgid|PPid|TracerPid|Threads|Sig|Shd)' /proc/$p/status
    for t in /proc/$p/task/*; do
      echo "--- task ${t##*/} $(cut -d')' -f2 $t/stat | cut -d' ' -f2-4) wchan=$(cat $t/wchan) syscall=$(cat $t/syscall)"
      grep -E '^(State|Sig|Shd)' $t/status | tr '\n' ' '; echo
      sudo cat $t/stack
    done
    d=$DR_DEBUG; [ "$w" = base ] && d=$(ls $HOME/.cache/v3compat/dr-177684b4*/lib64/release/libdynamorio.so.debug | head -1)
    sudo DR_DEBUG="$d" python3 lab/procdump.py $p
  done > "$1" 2>&1
}
declare -A bad cases mark
for w in $ARMS; do bad[$w]=0; mark[$w]=0; done
for i in $(seq $((N * 5))); do
  for w in $ARMS; do
    case $w in client|fix) pre="$RUN"; T=build/test/group_end;; base) pre=/tmp/base/build/inst/bin/v3compat-run; T=/tmp/base/build/test/group_end;; *) pre=env; T=build/test/group_end;; esac
    for c in "post segv 3" "post abrt 3" "post ill 3" "pre segv 139" "pre abrt 134" "pre ill 132"; do
      set -- $c; k="$w.$1.$2"; cases[$k]=$(( ${cases[$k]:-0} + 1 ))
      env ${VGE_STAMP:+TE_STAMP=1} TE_POSTMS=20 $pre -- "$T" 64 300 "$1" "$2" vfork >lab-out/o.txt 2>lab-out/e.txt &
      pid=$!; t=0
      while kill -0 $pid 2>/dev/null && [ $t -lt 300 ]; do sleep 0.2; t=$((t + 1)); done
      what=""
      if kill -0 $pid 2>/dev/null; then dump lab-out/bad/$k.$i.hang.txt; what="hang"; pkill -9 -x group_end; kill -9 $pid; fi
      wait $pid; rc=$?
      grep -q "@@VGE" lab-out/e.txt && { mark[$w]=$((mark[$w] + 1)); echo "$k round $i" >> lab-out/marks.txt; }
      [ -z "$what" ] && [ $rc != "$3" ] && what="rc=$rc"
      wt=0; while pgrep -x group_end >/dev/null && [ $wt -lt 20 ]; do sleep 0.1; wt=$((wt + 1)); done
      if pgrep -x group_end >/dev/null; then
        dump lab-out/bad/$k.$i.outlived.txt; pkill -9 -x group_end; what="$what outlived"
      fi
      if [ -n "$what" ]; then
        bad[$w]=$((bad[$w] + 1)); echo "BAD $k round $i: rc=$rc want $3 $what"
        cp lab-out/o.txt lab-out/bad/$k.$i.out; cp lab-out/e.txt lab-out/bad/$k.$i.err
        echo "$k round $i rc=$rc $what" >> lab-out/bad/list.txt
      fi
    done
  done
done
for w in $ARMS; do
  echo "RESULT vge-$w: ${bad[$w]} bad cases in $((N * 5)) rounds ($N ctest runs, $((N * 30)) cases); @@VGE in ${mark[$w]} cases"
done
[ -f lab-out/bad/list.txt ] && awk '{print $1, $5, $6}' lab-out/bad/list.txt | sort | uniq -c | sed 's/^/RESULT  /'
exit 0
